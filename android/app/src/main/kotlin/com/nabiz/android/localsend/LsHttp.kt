package com.nabiz.android.localsend

import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.URLDecoder

/** Ayrıştırılmış HTTP/1.1 isteği (baslik kismi). Govde ayri akistir. Baslik adlari kucuk harf. */
class LsHttpRequest(
    val method: String,
    val path: String,
    val query: Map<String, String>,
    val headers: Map<String, String>,
) {
    /** Content-Length yoksa ve chunked degilse 0. */
    val contentLength: Long get() = headers["content-length"]?.trim()?.toLongOrNull()?.coerceAtLeast(0) ?: 0L
    val chunked: Boolean get() = headers["transfer-encoding"]?.contains("chunked", ignoreCase = true) == true
}

class LsHttpResponse(val status: Int, val body: String? = null) {
    companion object {
        fun json(status: Int, body: String) = LsHttpResponse(status, body)
        fun error(status: Int, message: String) = LsHttpResponse(status, "{\"message\":\"" + message.replace("\\", "\\\\").replace("\"", "\\\"") + "\"}")
    }
}

/** Bagimlilik gerektirmeyen en kucuk HTTP/1.1 sunucu yardimcilari. */
object LsHttp {
    private const val MAX_HEAD = 16 * 1024

    private fun readLine(ins: InputStream, limit: Int): String? {
        val sb = StringBuilder()
        while (true) {
            val b = ins.read()
            if (b < 0) return if (sb.isEmpty()) null else throw EOFException("baslik yarim")
            if (b == '\n'.code) break
            if (b != '\r'.code) sb.append(b.toChar())
            if (sb.length > limit) throw IOException("baslik cok uzun")
        }
        return sb.toString()
    }

    /** Istek satiri + basliklari okur. Baglanti bos kapandiysa null; bozuksa IOException. Akis tamponlu olmali (bayt bayt okur). */
    fun readRequest(ins: InputStream): LsHttpRequest? {
        val first = readLine(ins, 4096) ?: return null
        val parts = first.split(' ')
        if (parts.size < 3 || !parts[2].startsWith("HTTP/")) throw IOException("gecersiz istek satiri")
        val target = parts[1]
        val q = target.indexOf('?')
        val path = if (q >= 0) target.substring(0, q) else target
        val query = if (q >= 0) parseQuery(target.substring(q + 1)) else emptyMap()
        val headers = HashMap<String, String>()
        var total = first.length
        while (true) {
            val line = readLine(ins, MAX_HEAD) ?: throw EOFException("baslik yarim")
            if (line.isEmpty()) break
            total += line.length
            if (total > MAX_HEAD) throw IOException("baslik cok uzun")
            val c = line.indexOf(':')
            if (c <= 0) continue
            headers[line.substring(0, c).trim().lowercase()] = line.substring(c + 1).trim()
        }
        return LsHttpRequest(parts[0].uppercase(), path, query, headers)
    }

    fun parseQuery(q: String): Map<String, String> {
        val m = LinkedHashMap<String, String>()
        for (p in q.split('&')) {
            if (p.isEmpty()) continue
            val i = p.indexOf('=')
            val k = if (i >= 0) p.substring(0, i) else p
            val v = if (i >= 0) p.substring(i + 1) else ""
            try { m[URLDecoder.decode(k, "UTF-8")] = URLDecoder.decode(v, "UTF-8") } catch (_: Exception) { }
        }
        return m
    }

    /** Govde akisi: chunked ya da Content-Length sinirli. */
    fun bodyStream(ins: InputStream, req: LsHttpRequest): InputStream =
        if (req.chunked) ChunkedInputStream(ins) else BoundedInputStream(ins, req.contentLength)

    /** En cok `max` bayt okuyup metne cevirir; asarsa IOException. */
    fun readText(body: InputStream, max: Int): String {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(8192)
        while (true) {
            val n = body.read(buf)
            if (n < 0) break
            out.write(buf, 0, n)
            if (out.size() > max) throw IOException("govde cok buyuk")
        }
        return out.toString("UTF-8")
    }

    fun reason(status: Int): String = when (status) {
        200 -> "OK"; 204 -> "No Content"; 400 -> "Bad Request"; 401 -> "Unauthorized"; 403 -> "Forbidden"
        404 -> "Not Found"; 405 -> "Method Not Allowed"; 409 -> "Conflict"; 422 -> "Unprocessable Entity"
        429 -> "Too Many Requests"; else -> "Internal Server Error"
    }

    fun write(out: OutputStream, r: LsHttpResponse) {
        val body = (if (r.status == 204) null else r.body)?.toByteArray(Charsets.UTF_8)
        val sb = StringBuilder("HTTP/1.1 ${r.status} ${reason(r.status)}\r\n")
        if (body != null) sb.append("Content-Type: application/json; charset=utf-8\r\n")
        sb.append("Content-Length: ${body?.size ?: 0}\r\nConnection: close\r\n\r\n")
        out.write(sb.toString().toByteArray(Charsets.ISO_8859_1))
        if (body != null) out.write(body)
        out.flush()
    }
}

/** Content-Length kadar okur, sonra EOF. Govde kisa kesilirse EOFException. */
class BoundedInputStream(private val ins: InputStream, private var left: Long) : InputStream() {
    override fun read(): Int {
        if (left <= 0) return -1
        val b = ins.read()
        if (b < 0) throw EOFException("govde yarim")
        left--
        return b
    }

    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (left <= 0) return -1
        val n = ins.read(b, off, minOf(len.toLong(), left).toInt())
        if (n < 0) throw EOFException("govde yarim")
        left -= n
        return n
    }
}

/** `Transfer-Encoding: chunked` govdesi (uzantilar ve trailer yok sayilir). */
class ChunkedInputStream(private val ins: InputStream) : InputStream() {
    private var left = 0L
    private var done = false

    private fun line(): String {
        val sb = StringBuilder()
        while (true) {
            val b = ins.read()
            if (b < 0) throw EOFException("chunk yarim")
            if (b == '\n'.code) break
            if (b != '\r'.code) sb.append(b.toChar())
            if (sb.length > 64) throw IOException("chunk satiri cok uzun")
        }
        return sb.toString()
    }

    private fun next() {
        val l = line().substringBefore(';').trim()
        left = l.toLongOrNull(16) ?: throw IOException("gecersiz chunk boyutu")
        if (left == 0L) {
            done = true
            while (line().isNotEmpty()) { /* trailer */ }
        }
    }

    override fun read(): Int {
        val one = ByteArray(1)
        return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xFF
    }

    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (done) return -1
        if (left == 0L) { next(); if (done) return -1 }
        val n = ins.read(b, off, minOf(len.toLong(), left).toInt())
        if (n < 0) throw EOFException("chunk yarim")
        left -= n
        if (left == 0L) line()   // chunk sonu CRLF
        return n
    }
}
