package com.nabiz.android.peer

import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Soyut tasima: bolum 2 cerceve akisi (`uzunluk(4) || yuk`). TCP soketi ya da role misafir soketi (bolum 17.4) olabilir.
 * `output`a her yazma tam cerceve(ler) icermelidir; `input` tam cerceveler olarak okunur.
 */
interface FrameTransport : Closeable {
    val input: InputStream
    val output: OutputStream
    fun setReadTimeout(ms: Int)
}

class TcpTransport(private val socket: Socket) : FrameTransport {
    override val input: InputStream get() = socket.getInputStream()
    override val output: OutputStream get() = socket.getOutputStream()
    override fun setReadTimeout(ms: Int) { socket.soTimeout = ms }
    override fun close() { try { socket.close() } catch (_: Exception) { } }
}

/** Hiz siniri (sanal zaman cizelgesi): `bytesPerSec`i asmamak icin `al` gerektiginde uyutur. Saat ve uyku enjekte edilir. */
class RateLimiter(
    private val bytesPerSec: Long,
    private val nowNs: () -> Long = System::nanoTime,
    private val sleepNs: (Long) -> Unit = { ns -> Thread.sleep(ns / 1_000_000, (ns % 1_000_000).toInt()) },
    private val burstNs: Long = 250_000_000L,
) {
    private var nextFree = 0L

    @Synchronized
    fun al(n: Int) {
        val now = nowNs()
        if (nextFree < now) nextFree = now
        nextFree += n * 1_000_000_000L / bytesPerSec
        val wait = nextFree - now - burstNs
        if (wait > 0) sleepNs(wait)
    }
}

/**
 * Role misafir soketinin sanal TCP akisi (bolum 17.4): her WS ikili mesaji = bir cerceve YUKU (uzunluk oneki yok).
 * `input` yuklere 4 bayt uzunluk onekini ekleyip akis gibi sunar; `output` tam cerceveleri ayirip uzunluk onekini soyarak `gonder`e verir.
 * `0xFF 0x00` mesaji ya da `uzakKapandi` akisi sonlandirir. Ag icermez, JVM testlidir.
 */
class RelayVirtualStream(
    private val gonder: (ByteArray) -> Unit,
    private val hiz: RateLimiter? = null,
) : Closeable {
    private val kuyruk = LinkedBlockingQueue<ByteArray>()
    private val eof = ByteArray(0)
    @Volatile private var okumaZamanAsimi = 0
    @Volatile private var kapali = false
    private var cur: ByteArray? = null
    private var pos = 0
    private var pend = ByteArray(0)

    fun setReadTimeout(ms: Int) { okumaZamanAsimi = ms }

    /** Roleden gelen ikili mesaj (hedef no soyulmus). */
    fun mesajAlindi(m: ByteArray) {
        if (kapali) return
        if (UzakOda.kapatmaMesaji(m)) { uzakKapandi(); return }
        if (m.isEmpty() || m.size > PeerFraming.MAX_PAYLOAD) { uzakKapandi(); return }
        val f = ByteArray(4 + m.size)
        f[0] = (m.size ushr 24).toByte(); f[1] = (m.size ushr 16).toByte(); f[2] = (m.size ushr 8).toByte(); f[3] = m.size.toByte()
        System.arraycopy(m, 0, f, 4, m.size)
        kuyruk.offer(f)
    }

    /** Karsi taraf / role kapandi: okuma EOF verir. */
    fun uzakKapandi() {
        if (kapali) return
        kapali = true
        kuyruk.offer(eof)
    }

    override fun close() { uzakKapandi() }

    val input: InputStream = object : InputStream() {
        override fun read(): Int {
            val b = ByteArray(1)
            return if (read(b, 0, 1) < 0) -1 else b[0].toInt() and 0xFF
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (len == 0) return 0
            var c = cur
            if (c == null || pos >= c.size) {
                val t = okumaZamanAsimi
                val n = if (t > 0) kuyruk.poll(t.toLong(), TimeUnit.MILLISECONDS) ?: throw SocketTimeoutException("role okuma zaman asimi") else kuyruk.take()
                if (n === eof) { kuyruk.offer(eof); cur = null; return -1 }
                cur = n; pos = 0; c = n
            }
            val k = minOf(len, c.size - pos)
            System.arraycopy(c, pos, b, off, k)
            pos += k
            return k
        }
    }

    val output: OutputStream = object : OutputStream() {
        override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)

        @Synchronized
        override fun write(b: ByteArray, off: Int, len: Int) {
            if (kapali) throw IOException("role kapali")
            // Yarim cerceve yoksa (olagan durum: her write tam cerceve) gelen dizi kopyalanmadan ayristirilir.
            val data: ByteArray
            var p: Int
            val end: Int
            if (pend.isEmpty()) { data = b; p = off; end = off + len }
            else { data = pend + b.copyOfRange(off, off + len); p = 0; end = data.size }
            while (end - p >= 4) {
                val n = ((data[p].toLong() and 0xFF) shl 24) or ((data[p + 1].toLong() and 0xFF) shl 16) or ((data[p + 2].toLong() and 0xFF) shl 8) or (data[p + 3].toLong() and 0xFF)
                if (n < 1 || n > PeerFraming.MAX_PAYLOAD) throw IOException("cerceve uzunlugu gecersiz")
                if (end - p < 4 + n) break
                val payload = data.copyOfRange(p + 4, p + 4 + n.toInt())
                hiz?.al(payload.size)
                gonder(payload)
                p += 4 + n.toInt()
            }
            pend = if (p >= end) ByteArray(0) else data.copyOfRange(p, end)
        }
    }
}
