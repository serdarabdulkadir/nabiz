package com.nabiz.android.peer

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** Role WebSocket istemcisi icin ortak OkHttp ornegi (zaman asimsiz okuma; ping'i biz yollariz). */
object RelayHttp {
    val client: OkHttpClient by lazy {
        OkHttpClient.Builder().connectTimeout(10, TimeUnit.SECONDS).readTimeout(0, TimeUnit.MILLISECONDS).build()
    }
}

/**
 * Role misafir soketi (bolum 17.4): `wss://<site>/ws/<odaId>?r=g`. `host-var` gelene dek `open` bloklar;
 * sonra sanal TCP akisi gibi calisir. Misafir host'a ulasamazsa (host-yok) `open` IOException atar.
 * Kontrol kanali icin bir, Aktar veri kanali icin her aktarimda ayri soket acilir.
 */
class RelayGuestTransport private constructor(
    private val url: String,
    hizBytesPerSec: Long?,
) : FrameTransport {
    private val hostVar = CountDownLatch(1)
    @Volatile private var hostBulundu = false
    @Volatile private var basarisiz: String? = null
    private lateinit var ws: WebSocket
    private val ping: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "uzak-ping").apply { isDaemon = true } }
    private val akis = RelayVirtualStream(
        gonder = { p ->
            // OkHttp giden kuyrugu 16 MiB'i asarsa soketi kapatir: kuyruk 8 MiB'in altina inene dek bekle
            // (en cok 8 MiB + 1 cerceve). OkHttp'de bosalma olayi yok; 2 ms yoklama, kuyrukta hala >= 8 MiB oldugundan
            // soket bu arada bos kalmaz (32 MiB/sn'de 8 MiB ~250 ms veri). Eskiden 4 MiB / 5 ms.
            var waited = 0
            while (ws.queueSize() > 8L * 1024 * 1024 && basarisiz == null && waited < 15000) { Thread.sleep(2); waited++ }
            if (!ws.send(p.toByteString())) throw IOException("role gonderilemedi")
        },
        hiz = hizBytesPerSec?.let { RateLimiter(it) },
    )

    override val input: InputStream get() = akis.input
    override val output: OutputStream get() = akis.output
    override fun setReadTimeout(ms: Int) = akis.setReadTimeout(ms)

    override fun close() {
        ping.shutdownNow()
        akis.close()
        try { ws.close(1000, null) } catch (_: Exception) { }
        try { ws.cancel() } catch (_: Exception) { }
    }

    private fun baslat(client: OkHttpClient) {
        ws = client.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                val t = try { (PeerJson.parse(text) as? Map<*, *>)?.get("t") as? String } catch (_: Exception) { null }
                when (t) {
                    "host-var" -> if (!hostBulundu) { hostBulundu = true; hostVar.countDown() } else akis.uzakKapandi()
                    // Baglanti kurulduktan sonra host dustu: Mac tum misafirleri kapatmis sayar, yeniden el sikisilir.
                    "host-yok" -> if (hostBulundu) akis.uzakKapandi()
                }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) { akis.mesajAlindi(bytes.toByteArray()) }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                basarisiz = "kapandi $code"
                akis.uzakKapandi()
                hostVar.countDown()
                webSocket.close(1000, null)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { basarisiz = "kapandi $code"; akis.uzakKapandi(); hostVar.countDown() }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                basarisiz = t.message ?: "hata"
                akis.uzakKapandi()
                hostVar.countDown()
            }
        })
        // Sozlesme: "ping" metnine calisma zamani "pong" der (30 sn).
        ping.scheduleWithFixedDelay({ try { ws.send("ping") } catch (_: Exception) { } }, 30, 30, TimeUnit.SECONDS)
    }

    companion object {
        /** Baglanir ve `host-var` bekler (en cok `beklemeMs`). Hata / host yok: IOException (kaynaklar kapatilir). */
        fun open(url: String, beklemeMs: Long = 15_000, hizBytesPerSec: Long? = null, client: OkHttpClient = RelayHttp.client): RelayGuestTransport {
            val t = RelayGuestTransport(url, hizBytesPerSec)
            t.baslat(client)
            val ok = try { t.hostVar.await(beklemeMs, TimeUnit.MILLISECONDS) } catch (e: InterruptedException) { t.close(); throw IOException("kesildi") }
            if (!ok || !t.hostBulundu) {
                val why = t.basarisiz ?: "host yok"
                t.close()
                throw IOException("role: $why")
            }
            return t
        }
    }
}
