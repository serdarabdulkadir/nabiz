package com.nabiz.android.localsend

import java.io.BufferedInputStream
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.FileNotFoundException
import java.io.FilterOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ProtocolException
import java.net.Socket
import java.net.URL

/**
 * Sifresiz (duz HTTP) LocalSend hedefi yalniz yerel ag adresi olabilir. Karar yalniz IP DEGISMEZINDEN verilir (DNS yok):
 * IPv4 10/8, 172.16/12, 192.168/16, 100.64/10 (Tailscale / CGNAT), 169.254/16, 127/8; IPv6 ::1, fe80::/10, fc00::/7;
 * `localhost`. Ad, genel adres, 0.0.0.0, cokluyayin reddedilir.
 */
object LsYerelAg {
    fun yerelMi(host: String): Boolean = adres(host) != null

    /** Yerel ise cozumlenmis adres (DNS'siz), degilse null. */
    fun adres(host: String): InetAddress? {
        val h = host.trim().removePrefix("[").removeSuffix("]").substringBefore('%')
        if (h.isEmpty()) return null
        if (h.equals("localhost", ignoreCase = true)) return InetAddress.getLoopbackAddress()
        val v4 = ipv4(h)
        if (v4 != null) return if (yerelV4(v4)) InetAddress.getByAddress(v4) else null
        if (!h.contains(':') || !h.all { it.isLetterOrDigit() || it == ':' || it == '.' }) return null
        // Iki nokta iceren deger IP degismezidir: getByName DNS'e gitmez.
        val a = try { InetAddress.getByName(h) } catch (_: Exception) { return null }
        return when (a) {
            is Inet4Address -> if (yerelV4(a.address)) a else null      // ::ffff:a.b.c.d
            is Inet6Address -> {
                val b = a.address
                val ula = (b[0].toInt() and 0xFE) == 0xFC
                if (a.isLoopbackAddress || a.isLinkLocalAddress || ula) a else null
            }
            else -> null
        }
    }

    /** Ondalik noktali dort parca (0-255); degilse null. */
    private fun ipv4(h: String): ByteArray? {
        val p = h.split('.')
        if (p.size != 4) return null
        val out = ByteArray(4)
        for ((i, s) in p.withIndex()) {
            if (s.isEmpty() || s.length > 3 || !s.all { it in '0'..'9' }) return null
            val v = s.toInt()
            if (v > 255) return null
            out[i] = v.toByte()
        }
        return out
    }

    private fun yerelV4(b: ByteArray): Boolean {
        val a = b[0].toInt() and 0xFF
        val c = b[1].toInt() and 0xFF
        return a == 10 || a == 127 ||
            (a == 172 && c in 16..31) ||
            (a == 192 && c == 168) ||
            (a == 100 && c in 64..127) ||
            (a == 169 && c == 254)
    }
}

/**
 * Duz HTTP/1.1 istemcisi (ham soket). Platform HttpURLConnection'i `cleartextTrafficPermitted=false` politikasinda duz
 * HTTP'yi reddeder; LocalSend'in yerel ag hedefleri icin bu sinif kullanilir. Hedef `LsYerelAg` ile dogrulanmadan
 * baglanilmaz. Desteklenen: istek yontemi, basliklar, sabit uzunluklu (ya da tamponlu) govde, Content-Length /
 * chunked / kapanisa dek yanit. Yonlendirme izlenmez, proxy yok.
 */
class LsDuzHttpConnection(url: URL) : HttpURLConnection(url) {
    private val istek = LinkedHashMap<String, String>()
    private var soket: Socket? = null
    private var cikis: OutputStream? = null
    private var govde: SinirliCikis? = null
    private var tampon: ByteArrayOutputStream? = null
    private var basGitti = false
    private var kod = -1
    private var mesaj: String? = null
    private var yanitBaslik: Map<String, String> = emptyMap()
    private var yanit: InputStream? = null

    override fun setRequestProperty(key: String, value: String?) {
        if (connected) throw IllegalStateException("baglandi")
        istek.keys.firstOrNull { it.equals(key, ignoreCase = true) }?.let { istek.remove(it) }
        if (value != null) istek[key] = value
    }

    override fun addRequestProperty(key: String, value: String?) = setRequestProperty(key, value)

    override fun getRequestProperty(key: String?): String? = istek.entries.firstOrNull { it.key.equals(key, ignoreCase = true) }?.value

    override fun usingProxy(): Boolean = false

    override fun connect() {
        if (connected) return
        val adr = LsYerelAg.adres(url.host) ?: throw IOException("yerel ag disi sifresiz hedef reddedildi")
        val port = if (url.port > 0) url.port else 80
        val s = Socket()
        try {
            s.tcpNoDelay = true
            s.connect(InetSocketAddress(adr, port), connectTimeout)
            s.soTimeout = readTimeout
        } catch (e: IOException) {
            try { s.close() } catch (_: Exception) { }
            throw e
        }
        soket = s
        cikis = s.getOutputStream().buffered(64 * 1024)
        connected = true
    }

    private fun uzunluk(): Long = when {
        fixedContentLengthLong >= 0 -> fixedContentLengthLong
        fixedContentLength >= 0 -> fixedContentLength.toLong()
        else -> -1L
    }

    private fun temiz(s: String): Boolean = s.none { it == '\r' || it == '\n' || it.code > 0xFF }

    private fun basYaz(len: Long) {
        connect()
        val yol = url.path.ifEmpty { "/" } + (url.query?.let { "?$it" } ?: "")
        val hostBaslik = url.host + if (url.port > 0) ":${url.port}" else ""
        val sb = StringBuilder("$method $yol HTTP/1.1\r\nHost: $hostBaslik\r\nConnection: close\r\n")
        for ((k, v) in istek) {
            val kl = k.lowercase()
            if (kl == "host" || kl == "connection" || kl == "content-length" || kl == "transfer-encoding") continue
            if (!temiz(k) || !temiz(v)) throw ProtocolException("gecersiz baslik")
            sb.append(k).append(": ").append(v).append("\r\n")
        }
        if (len >= 0) sb.append("Content-Length: ").append(len).append("\r\n")
        sb.append("\r\n")
        if (!temiz(yol)) throw ProtocolException("gecersiz yol")
        cikis!!.write(sb.toString().toByteArray(Charsets.ISO_8859_1))
        basGitti = true
    }

    override fun getOutputStream(): OutputStream {
        govde?.let { return it }
        tampon?.let { return KapanmayanCikis(it) }
        if (!doOutput) throw ProtocolException("doOutput kapali")
        if (kod >= 0) throw ProtocolException("yanit okundu")
        val len = uzunluk()
        if (len < 0) {
            val t = ByteArrayOutputStream()
            tampon = t
            return KapanmayanCikis(t)
        }
        basYaz(len)
        return SinirliCikis(cikis!!, len).also { govde = it }
    }

    private fun gonder() {
        if (!basGitti) {
            val t = tampon
            when {
                t != null -> { basYaz(t.size().toLong()); t.writeTo(cikis!!) }
                doOutput || method == "POST" || method == "PUT" -> basYaz(0)
                else -> basYaz(-1)
            }
        }
        govde?.let { if (it.kalan != 0L) throw IOException("govde eksik") }
        cikis!!.flush()
    }

    override fun getResponseCode(): Int {
        if (kod >= 0) return kod
        gonder()
        val s = soket!!
        s.soTimeout = readTimeout
        val ins = BufferedInputStream(s.getInputStream(), 16 * 1024)
        while (true) {
            val ilk = satir(ins) ?: throw EOFException("yanit yok")
            val p = ilk.split(' ', limit = 3)
            if (p.size < 2 || !p[0].startsWith("HTTP/")) throw ProtocolException("gecersiz durum satiri")
            val c = p[1].toIntOrNull() ?: throw ProtocolException("gecersiz durum kodu")
            val h = HashMap<String, String>()
            var toplam = 0
            while (true) {
                val l = satir(ins) ?: throw EOFException("baslik yarim")
                if (l.isEmpty()) break
                toplam += l.length
                if (toplam > 16 * 1024) throw IOException("baslik cok uzun")
                val i = l.indexOf(':')
                if (i > 0) h[l.substring(0, i).trim().lowercase()] = l.substring(i + 1).trim()
            }
            if (c in 100..199) continue      // 100 Continue vb.
            kod = c; mesaj = p.getOrNull(2); yanitBaslik = h
            break
        }
        val bos = kod == 204 || kod == 304 || method == "HEAD"
        val cl = yanitBaslik["content-length"]?.toLongOrNull()
        yanit = when {
            bos -> ByteArrayInputStream(ByteArray(0))
            yanitBaslik["transfer-encoding"]?.contains("chunked", ignoreCase = true) == true -> ChunkedInputStream(ins)
            cl != null -> BoundedInputStream(ins, cl.coerceAtLeast(0))
            else -> ins
        }
        return kod
    }

    override fun getResponseMessage(): String? { getResponseCode(); return mesaj }

    override fun getInputStream(): InputStream {
        val c = getResponseCode()
        if (c >= 400) throw if (c == 404) FileNotFoundException(url.toString()) else IOException("HTTP $c")
        return yanit!!
    }

    override fun getErrorStream(): InputStream? = if (kod >= 400) yanit else null

    override fun getHeaderField(name: String?): String? = name?.let { yanitBaslik[it.lowercase()] }

    override fun disconnect() {
        try { soket?.close() } catch (_: Exception) { }
    }

    private fun satir(ins: InputStream): String? {
        val sb = StringBuilder()
        while (true) {
            val b = ins.read()
            if (b < 0) return if (sb.isEmpty()) null else throw EOFException("satir yarim")
            if (b == '\n'.code) break
            if (b != '\r'.code) sb.append(b.toChar())
            if (sb.length > 8192) throw IOException("satir cok uzun")
        }
        return sb.toString()
    }

    /** Sabit uzunluklu govde: fazlasi hata; `close` soketi kapatmaz, yalniz bosaltir. */
    private class SinirliCikis(out: OutputStream, var kalan: Long) : FilterOutputStream(out) {
        override fun write(b: Int) {
            if (kalan <= 0) throw IOException("govde uzunlugu asildi")
            out.write(b); kalan--
        }
        override fun write(b: ByteArray, off: Int, len: Int) {
            if (len > kalan) throw IOException("govde uzunlugu asildi")
            out.write(b, off, len); kalan -= len
        }
        override fun close() { out.flush() }
    }

    private class KapanmayanCikis(out: OutputStream) : FilterOutputStream(out) {
        override fun write(b: ByteArray, off: Int, len: Int) { out.write(b, off, len) }
        override fun close() { }
    }
}
