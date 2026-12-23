package com.nabiz.android.localsend

import com.nabiz.android.dil.t
import android.util.Log
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.Closeable
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket

/**
 * LocalSend sunucusu: tek TCP portunda iki mod (HTTP/1.1, baglanti basina bir istek, Connection: close; keep-alive yok).
 * Ilk bayt 0x16 (TLS el sikisma kaydi) ise baytlar yalniz 127.0.0.1'e bagli ic `SSLServerSocket`'e aktarilir; degilse
 * duz HTTP islenir. Aktarimda gercek kaynak IP, on tarafin ic baglantidaki yerel portu -> baglanti eslemesiyle korunur;
 * eslemesi olmayan ic baglanti reddedilir. `strict` aciksa duz HTTP isteklerinin hepsi 403 alir.
 * Sinirlar: toplam ve IP basina esamanli baglanti; el sikisma + istek basligi icin TOPLAM sure (`headTimeoutMs`),
 * upload disindaki govdeler icin toplam sure (`bodyTimeoutMs`). Havuzlar ayridir (baglanti / pompa / TLS isleyici).
 */
class LsServer(
    private val core: LsReceiverCore,
    private val port: Int = LS_PORT,
    private val tls: () -> SSLContext? = { null },
    private val strict: () -> Boolean = { false },
    private val maxConnections: Int = 64,
    private val maxPerIp: Int = 8,
    private val headTimeoutMs: Long = 15_000,
    private val bodyTimeoutMs: Long = 30_000,
    /** Calisirken bir dinleyici kendiliginden oldu (`running` / `tlsActive` guncellenmis durumda). */
    private val onListenerDown: () -> Unit = {},
) {
    /** Bir agdan gelen baglanti. Sure dolunca duz soketleri kapatilir (damlatilan bayt sureyi uzatmaz). */
    private class Conn(val ip: String, private val timer: ScheduledThreadPoolExecutor, raw: Socket) {
        /** Ag soketi ve (TLS ise) ic aktarim soketi. */
        val sockets = CopyOnWriteArrayList<Socket>().apply { add(raw) }
        /** Yanitin yazildigi an (nanoTime); 0 = henuz yanitlanmadi. */
        @Volatile var answeredAt = 0L
        private var deadline: ScheduledFuture<*>? = null

        @Synchronized fun limit(ms: Long) {
            deadline?.cancel(false)
            deadline = try { timer.schedule(Runnable { kill() }, ms, TimeUnit.MILLISECONDS) } catch (_: Exception) { null }
        }

        @Synchronized fun unlimit() {
            deadline?.cancel(false)
            deadline = null
        }

        fun kill() = sockets.forEach { try { it.close() } catch (_: Exception) { } }
    }

    /** Bir start / stop omru. */
    private class Run(val front: ServerSocket, val inner: ServerSocket?, maxConnections: Int) {
        val connections = pool("nabiz-ls-http")
        val pumps = pool("nabiz-ls-pump")
        val secure = pool("nabiz-ls-tls")
        val timer = ScheduledThreadPoolExecutor(1) { r -> Thread(r, "nabiz-ls-timer").apply { isDaemon = true } }
            .apply { removeOnCancelPolicy = true }
        val slots = Semaphore(maxConnections)
        val open: MutableSet<Conn> = ConcurrentHashMap.newKeySet()
        /** Ic baglantinin yerel portu -> asil baglanti. */
        val sources = ConcurrentHashMap<Int, Conn>()
        private val byIp = HashMap<String, MutableList<Conn>>()
        @Volatile var closed = false

        /** IP basina sinir. Yaniti yazilmis, yalniz kapanmayi bekleyen en eski baglanti yenisine yer acar. */
        fun enter(c: Conn, max: Int): Boolean = synchronized(byIp) {
            val l = byIp.getOrPut(c.ip) { ArrayList() }
            if (l.size >= max) {
                val old = l.filter { it.answeredAt != 0L }.minByOrNull { it.answeredAt } ?: return false
                l.remove(old)
                old.kill()
            }
            l.add(c)
            true
        }

        fun leave(c: Conn) {
            synchronized(byIp) {
                val l = byIp[c.ip] ?: return
                l.remove(c)
                if (l.isEmpty()) byIp.remove(c.ip)
            }
        }

        private fun pool(name: String): ExecutorService =
            Executors.newCachedThreadPool { r -> Thread(r, name).apply { isDaemon = true } }
    }

    /** Govde sonuna gelince haber verir. */
    private class EofSignal(ins: InputStream, private val onEof: () -> Unit) : FilterInputStream(ins) {
        override fun read(): Int = super.read().also { if (it < 0) onEof() }
        override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, len).also { if (it < 0) onEof() }
    }

    @Volatile private var run: Run? = null

    /** Port alinamazsa false (baska uygulama kullaniyor olabilir). */
    @Synchronized fun start(): Boolean {
        if (run != null) return true
        val front = try {
            ServerSocket().apply {
                reuseAddress = true
                bind(InetSocketAddress(port))
            }
        } catch (e: Exception) {
            Log.w(TAG, "port acilamadi", e)
            return false
        }
        val r = Run(front, openInner(), maxConnections)
        run = r
        acceptLoop("nabiz-ls-accept", r, front) { admit(r, it) }
        r.inner?.let { s -> acceptLoop("nabiz-ls-tls-accept", r, s) { admitSecure(r, it) } }
        return true
    }

    @Synchronized fun stop() {
        val r = run ?: return
        run = null
        r.closed = true
        close(r.front)
        r.inner?.let { close(it) }
        r.open.forEach { it.kill() }       // ic TLS soketleri bunun uzerine EOF alir
        r.sources.clear()
        r.connections.shutdown(); r.pumps.shutdown(); r.secure.shutdown(); r.timer.shutdownNow()
    }

    val running: Boolean get() = run != null

    /** Calisirken TLS modu hazir mi. */
    val tlsActive: Boolean get() = run?.inner?.isClosed == false

    internal val boundPort: Int get() = run?.front?.localPort ?: -1
    internal val innerPort: Int get() = run?.inner?.localPort ?: -1
    internal val mappedSources: Int get() = run?.sources?.size ?: 0

    /** Test: bir dinleyicinin kendiliginden olmesini taklit eder. */
    internal fun breakListener(secure: Boolean) {
        val r = run ?: return
        (if (secure) r.inner else r.front)?.let { close(it) }
    }

    private fun openInner(): ServerSocket? {
        var s: SSLServerSocket? = null
        return try {
            val ctx = tls() ?: return null
            val sock = ctx.serverSocketFactory.createServerSocket() as SSLServerSocket
            s = sock
            sock.bind(InetSocketAddress(LOOPBACK, 0))
            val protocols = sock.supportedProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }
            if (protocols.isEmpty()) throw IOException("TLS 1.2 / 1.3 yok")
            sock.enabledProtocols = protocols.toTypedArray()
            sock.needClientAuth = false
            sock
        } catch (e: Exception) {
            Log.w(TAG, "TLS sunucusu acilamadi", e)
            s?.let { close(it) }
            null
        }
    }

    private fun acceptLoop(name: String, r: Run, server: ServerSocket, handle: (Socket) -> Unit) {
        Thread({
            var failures = 0
            while (!server.isClosed && failures < MAX_ACCEPT_FAILURES) {
                try {
                    val c = server.accept()
                    failures = 0
                    handle(c)
                } catch (_: Throwable) {                 // OutOfMemoryError dahil: uygulama dusmesin
                    if (server.isClosed) break
                    failures++
                    try { Thread.sleep(50) } catch (_: InterruptedException) { break }   // or. dosya tanimlayici bitti
                }
            }
            if (!r.closed) listenerDown(r, server)
        }, name).apply { isDaemon = true }.start()
    }

    private fun listenerDown(r: Run, server: ServerSocket) {
        synchronized(this) {
            if (run !== r) return
            Log.w(TAG, "dinleyici durdu")
            if (server === r.front) stop() else close(server)
        }
        onListenerDown()       // kilit disinda (cagiran kendi kilidini alabilir)
    }

    /** Ag tarafindan gelen baglanti: sinirlar icindeyse kendi is parcaciginda islenir (accept dongusu bloklanmaz). */
    private fun admit(r: Run, c: Socket) {
        val conn = Conn(hostOf(c), r.timer, c)
        if (!r.enter(conn, maxPerIp)) { close(c); return }
        if (!r.slots.tryAcquire()) { r.leave(conn); close(c); return }
        r.open += conn
        val done = {
            conn.unlimit()
            conn.kill()
            r.open -= conn
            r.leave(conn)
            r.slots.release()
        }
        if (r.closed) { done(); return }
        try {
            conn.limit(headTimeoutMs)
            r.connections.execute {
                try { front(r, conn, c) } catch (_: Exception) { } catch (_: OutOfMemoryError) { } finally { done() }
            }
        } catch (_: Throwable) { done() }       // "is parcacigi acilamadi" da OutOfMemoryError'dur
    }

    private fun front(r: Run, conn: Conn, c: Socket) {
        c.soTimeout = IO_TIMEOUT_MS
        c.receiveBufferSize = 1 shl 20
        val ins = BufferedInputStream(c.getInputStream(), 256 * 1024)
        ins.mark(1)
        val first = ins.read()
        if (first < 0) return
        ins.reset()
        if (first == TLS_HANDSHAKE) {
            relay(r, conn, c, ins)
        } else {
            val out = BufferedOutputStream(c.getOutputStream())
            if (exchange(conn, ins, out, strict)) linger(c, ins)
        }
    }

    /** Tek istek / yanit. `refused`: bu baglantinin (duz HTTP) simdi reddedilip reddedilmedigi. Istek gelmediyse false. */
    private fun exchange(conn: Conn, ins: InputStream, out: OutputStream, refused: () -> Boolean): Boolean {
        val req = try {
            LsHttp.readRequest(ins) ?: return false
        } catch (e: IOException) {
            if (!refused()) throw e
            null                      // bozuk istek de 403 alir
        }
        val resp = if (req == null) LsReceiverCore.plainRefusal() else try {
            val raw = LsHttp.bodyStream(ins, req)
            val body = if (req.path == "$LS_API/upload") {
                conn.unlimit()                 // buyuk dosya: yalniz okuma basina sinir
                raw
            } else {
                conn.limit(bodyTimeoutMs)      // govde bitince kalkar (onay beklemesi sureye girmez)
                EofSignal(raw) { conn.unlimit() }
            }
            core.handle(req, body, conn.ip, refused)
        } catch (e: IOException) {
            LsHttpResponse.error(400, t("Bozuk istek"))
        } catch (e: Exception) {
            Log.w(TAG, "istek hatasi", e)
            LsHttpResponse.error(500, t("Sunucu hatası"))
        } catch (e: OutOfMemoryError) {
            LsHttpResponse.error(500, t("Sunucu hatası"))
        }
        conn.limit(LINGER_TOTAL_MS)            // yanit yazimi + kapanis beklemesi
        LsHttp.write(out, resp)
        conn.answeredAt = System.nanoTime()
        return true
    }

    /**
     * Son yanit kaybolmasin: okunmamis veriyle kapatmak baglantiyi sifirlar (RST). Yazma yonu kapatilir ve karsi taraf
     * kapatana dek kalan veri (sinirli) okunup atilir.
     */
    private fun linger(s: Socket, ins: InputStream) {
        try { s.shutdownOutput() } catch (_: Exception) { }      // Android SSLSocket desteklemez; sorun degil
        try {
            s.soTimeout = LINGER_IDLE_MS
            val buf = ByteArray(32 * 1024)
            var total = 0L
            while (total < LINGER_MAX_BYTES) {
                val n = ins.read(buf)
                if (n < 0) break
                total += n
            }
        } catch (_: Exception) { }
    }

    /** TLS baytlarini ic sunucuya iki yonlu aktarir. Sureleri ic isleyici yonetir (o kapatinca burasi biter). */
    private fun relay(r: Run, conn: Conn, c: Socket, ins: InputStream) {
        val inner = r.inner ?: return
        val s = Socket()
        var localPort = -1
        conn.sockets += s
        try {
            if (r.closed || c.isClosed) return
            // Ic loopback soketi de buyuk tamponlu: iki pompa is parcacigi arasinda cekirdek tamponu boru hatti gorevi gorur.
            try { s.sendBufferSize = 1 shl 20; s.receiveBufferSize = 1 shl 20 } catch (_: Exception) { }
            s.bind(InetSocketAddress(LOOPBACK, 0))
            localPort = s.localPort
            r.sources[localPort] = conn            // esleme baglantidan ONCE: ic accept onu mutlaka gorur
            s.connect(InetSocketAddress(LOOPBACK, inner.localPort), 5_000)
            c.soTimeout = 0
            val upDone = CountDownLatch(1)
            val toInner = s.getOutputStream()
            r.pumps.execute {
                try {
                    pump(ins, toInner)
                } catch (_: Exception) {
                } catch (_: OutOfMemoryError) {
                } finally {
                    // Yarim kapanma: ic sunucu EOF gorur, yaniti yine de geri akabilir.
                    try { s.shutdownOutput() } catch (_: Exception) { }
                    upDone.countDown()
                }
            }
            pump(s.getInputStream(), c.getOutputStream())
            c.shutdownOutput()
            upDone.await(LINGER_IDLE_MS.toLong(), TimeUnit.MILLISECONDS)
        } finally {
            if (localPort >= 0) r.sources.remove(localPort)   // soket kapanmadan: port yeniden kullanilmadan silinir
            close(s)
        }
    }

    private fun pump(from: InputStream, to: OutputStream) {
        val buf = ByteArray(256 * 1024)
        while (true) {
            val n = from.read(buf)
            if (n < 0) break
            to.write(buf, 0, n)
        }
        to.flush()
    }

    private fun admitSecure(r: Run, c: Socket) {
        val conn = if (c.inetAddress?.isLoopbackAddress == true) r.sources[c.port] else null
        if (conn == null || r.closed) { close(c); return }
        try {
            r.secure.execute {
                try {
                    c.use {
                        it.soTimeout = IO_TIMEOUT_MS
                        val ins = BufferedInputStream(it.getInputStream(), 256 * 1024)
                        val out = BufferedOutputStream(it.getOutputStream())
                        if (exchange(conn, ins, out, NEVER)) linger(it, ins)
                    }
                } catch (_: Exception) { } catch (_: OutOfMemoryError) { }
            }
        } catch (_: Throwable) { close(c) }
    }

    private fun hostOf(c: Socket): String =
        (c.remoteSocketAddress as? InetSocketAddress)?.address?.hostAddress?.substringBefore('%').orEmpty()

    private fun close(c: Closeable) {
        try { c.close() } catch (_: Exception) { }
    }

    private companion object {
        const val TAG = "NabizLocalSend"
        const val TLS_HANDSHAKE = 0x16
        const val IO_TIMEOUT_MS = 30_000
        const val LINGER_IDLE_MS = 3_000
        const val LINGER_TOTAL_MS = 10_000L
        const val LINGER_MAX_BYTES = 8L * 1024 * 1024
        const val MAX_ACCEPT_FAILURES = 200
        val NEVER: () -> Boolean = { false }
        val LOOPBACK: InetAddress = InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))
    }
}
