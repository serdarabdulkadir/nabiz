package com.nabiz.android.peer

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Ayni anda iki [EsBaglantisi], sahte tasima ve sahte Mac ile (android.* yok). */
class EsBaglantisiTest {
    /** Bellek ici tasima: yazilan bayt sahte Mac'e gider, onun yanitlari okuma kuyruguna duser. */
    private class SahteMac(private val ad: String, telefonPub: ByteArray) : FrameTransport {
        private val anahtar = P256.generate()
        val pub = anahtar.second
        val gelen = CopyOnWriteArrayList<PeerMessage>()
        private val kuyruk = LinkedBlockingQueue<ByteArray>()
        private val eof = ByteArray(0)
        @Volatile private var zamanAsimi = 0
        private val oturum = PeerSession(
            PeerRole.MAC, P256.privateKeyFromRaw(anahtar.first), pub, ad, telefonPub, ByteArray(16) { it.toByte() },
            PeerMessage.Hello(ad, "1", 1, "id-$ad", "mac"),
        )

        private fun isle(e: List<PeerEvent>) = e.forEach {
            if (it is PeerEvent.Send) kuyruk.add(it.bytes)
            if (it is PeerEvent.Received) gelen += it.message
        }

        @Synchronized fun yolla(m: PeerMessage) = isle(oturum.send(m))

        override val input: InputStream = object : InputStream() {
            private var cur = eof
            private var pos = 0
            override fun read(): Int = throw UnsupportedOperationException()
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (pos >= cur.size) {
                    val n = (if (zamanAsimi > 0) kuyruk.poll(zamanAsimi.toLong(), TimeUnit.MILLISECONDS) else kuyruk.take())
                        ?: throw SocketTimeoutException()
                    if (n === eof) { kuyruk.add(eof); return -1 }
                    cur = n; pos = 0
                }
                val k = minOf(len, cur.size - pos)
                System.arraycopy(cur, pos, b, off, k)
                pos += k
                return k
            }
        }
        override val output: OutputStream = object : ByteArrayOutputStream() {
            override fun flush() {
                val b = toByteArray(); reset()
                synchronized(this@SahteMac) { isle(oturum.receive(b)) }
            }
        }
        override fun setReadTimeout(ms: Int) { zamanAsimi = ms }
        override fun close() { kuyruk.add(eof) }
    }

    private class Depo(private val kimlik: Pair<ByteArray, ByteArray>, override val eslesen: PinnedMac) : EsDeposu {
        override fun identity() = PeerIdentity(P256.privateKeyFromRaw(kimlik.first), kimlik.second)
        override val deviceId = "telefon"
        override var lastMac: SonAdres? = null
        override var remoteAddress: String? = null
        override var lastConnected = 0L
        override fun pin(mac: PinnedMac) {}
        override fun cihazIdSabitle(anahtar: ByteArray, id: String) {}
    }

    private class Kesif(mac: MacService) : EsKesif {
        override val found: StateFlow<List<MacService>> = MutableStateFlow(listOf(mac))
        override fun restart() {}
        override fun forget(id: String) {}
        override fun injectLast(id: String, name: String, host: InetAddress, port: Int) {}
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val akislar = EsAkislari()
    private val telefon = P256.generate()
    private val baglantilar = ArrayList<EsBaglantisi>()

    @After fun kapat() { baglantilar.forEach { it.stop() }; scope.cancel() }

    private fun bagla(ad: String): Pair<SahteMac, EsBaglantisi> {
        val mac = SahteMac(ad, telefon.second)
        val tasima = object : EsTasima {
            override fun tcp(host: InetAddress, port: Int, zamanAsimiMs: Int): FrameTransport = mac
            override fun role(url: String): FrameTransport = error("role yok")
        }
        val b = EsBaglantisi(
            Depo(telefon, PinnedMac("id-$ad", ad, mac.pub)),
            Kesif(MacService(ad, "id-$ad", ad, InetAddress.getLoopbackAddress(), 1)),
            tasima, akislar, "Telefon", "model", "1", { null },
        )
        baglantilar += b
        b.start(scope)
        return mac to b
    }

    private fun bekle(kosul: () -> Boolean) {
        val son = System.currentTimeMillis() + 10_000
        while (!kosul() && System.currentTimeMillis() < son) Thread.sleep(10)
        assertTrue(kosul())
    }

    @Test fun ikiEsAyniAndaKarismaz() {
        val alinan = CopyOnWriteArrayList<EsMesaj<PeerMessage>>()
        scope.launch(start = CoroutineStart.UNDISPATCHED) { akislar.aktar.collect { alinan += it } }
        val (macA, a) = bagla("A")
        val (macB, b) = bagla("B")
        val esA = EsId.of(macA.pub); val esB = EsId.of(macB.pub)
        bekle { a.hazirEs == esA && b.hazirEs == esB }

        // Yanlis ese adreslenen gonderim atilir.
        a.send(esB, PeerMessage.LinkAc("https://yanlis.example"))
        a.send(esA, PeerMessage.LinkAc("https://a.example"))
        b.send(esB, PeerMessage.LinkAc("https://b.example"))
        bekle { macA.gelen.any { it is PeerMessage.LinkAc } && macB.gelen.any { it is PeerMessage.LinkAc } }
        assertEquals(listOf("https://a.example"), macA.gelen.filterIsInstance<PeerMessage.LinkAc>().map { it.url })
        assertEquals(listOf("https://b.example"), macB.gelen.filterIsInstance<PeerMessage.LinkAc>().map { it.url })

        macB.yolla(PeerMessage.AktarIptal("b"))
        macA.yolla(PeerMessage.AktarIptal("a"))
        bekle { alinan.size == 2 }
        // Iki baglanti bagimsiz: varis sirasi degil, kaynak eslesmesi onemli.
        assertEquals(mapOf("a" to esA, "b" to esB), alinan.associate { (it.mesaj as PeerMessage.AktarIptal).aid to it.es })

        // Birini kapatmak otekinin oturumunu bozmaz.
        a.stop()
        assertEquals(null, a.hazirEs)
        assertEquals(esB, b.hazirEs)
        macB.yolla(PeerMessage.AktarIptal("y"))
        bekle { alinan.size == 3 }
        assertEquals(esB, alinan.last().es)
    }

    @Test fun kesifYenilemeIstekleriBirlesir() {
        var simdi = 0L
        var sayac = 0
        val y = KesifYenileme({ sayac++ }, araMs = 200, simdi = { simdi })
        y.basla(scope)
        y.iste()
        assertEquals(1, sayac)
        simdi = 10
        y.iste(); y.iste(); y.iste()
        assertEquals(1, sayac)
        bekle { sayac == 2 }
        Thread.sleep(250)
        assertEquals(2, sayac)
        y.durdur()
    }

    @Test fun agDegisinceYenilemeBeklemez() {
        var sayac = 0
        val y = KesifYenileme({ sayac++ }, araMs = 200, simdi = { 0L })
        y.basla(scope)
        y.iste(); y.iste()           // ikincisi bekliyor
        y.sifirla(); y.iste()
        assertEquals(2, sayac)
        Thread.sleep(300)
        assertEquals(2, sayac)       // bekleyen dusuruldu
        y.durdur()
    }
}
