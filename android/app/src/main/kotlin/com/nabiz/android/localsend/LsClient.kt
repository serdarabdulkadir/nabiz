package com.nabiz.android.localsend

import com.nabiz.android.dil.t
import com.nabiz.android.peer.AktarFile
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

class LsSendFile(val file: AktarFile, val open: () -> InputStream)

sealed class LsSendResult {
    object Done : LsSendResult()
    object Rejected : LsSendResult()
    object Busy : LsSendResult()
    object PinRequired : LsSendResult()
    object Cancelled : LsSendResult()
    class Failed(val detail: String) : LsSendResult()
}

/** Hedef cihaz URL'si (IPv6 koseli). */
fun lsBaseUrl(d: LsDevice, path: String, query: String = ""): URL {
    val host = if (d.ip.contains(':')) "[${d.ip}]" else d.ip
    return URL("${d.info.protocol}://$host:${d.info.port}$LS_API/$path" + if (query.isEmpty()) "" else "?$query")
}

fun lsEnc(s: String): String = URLEncoder.encode(s, "UTF-8")

/** Bir LocalSend gonderimi: prepare-upload, sonra HAM govdeli upload'lar (en cok 3 paralel). Engelleyicidir; IO is parcaciginda cagir. */
class LsSendJob(
    private val self: LsInfo,
    private val device: LsDevice,
    private val files: List<LsSendFile>,
    private val onAccepted: () -> Unit = {},
    private val onProgress: (Long) -> Unit = {},
    private val maxParallel: Int = 3,
) {
    @Volatile private var cancelled = false
    @Volatile private var sessionId: String? = null
    private val conns = ConcurrentHashMap.newKeySet<HttpURLConnection>()
    private val sent = AtomicLong(0)

    fun cancel() {
        cancelled = true
        conns.forEach { try { it.disconnect() } catch (_: Exception) { } }
    }

    private fun conn(url: URL): HttpURLConnection {
        val c = LsTls.open(url, device.info.fingerprint)
        c.connectTimeout = 5_000
        conns += c
        return c
    }

    private fun lsFiles(): List<LsFile> = files.map { f ->
        LsFile(f.file.fid.toString(), f.file.ad, f.file.boyut, f.file.tur, null, f.file.degisme)
    }

    fun run(): LsSendResult {
        val prep = try { prepare() } catch (e: javax.net.ssl.SSLException) {
            return if (cancelled) LsSendResult.Cancelled else LsSendResult.Failed(t("Cihaz kimliği doğrulanamadı"))
        } catch (e: IOException) {
            return if (cancelled) LsSendResult.Cancelled else LsSendResult.Failed(t("Bağlanılamadı"))
        }
        if (prep !is Prep.Ok) return when (prep) {
            Prep.Rejected -> LsSendResult.Rejected
            Prep.Busy -> LsSendResult.Busy
            Prep.Pin -> LsSendResult.PinRequired
            Prep.Empty -> LsSendResult.Done
            is Prep.Error -> LsSendResult.Failed(prep.detail)
            else -> LsSendResult.Failed(t("Hata"))
        }
        sessionId = prep.res.sessionId
        onAccepted()
        val pool = Executors.newFixedThreadPool(minOf(maxParallel, files.size).coerceAtLeast(1)) { r -> Thread(r, "nabiz-ls-up").apply { isDaemon = true } }
        val failures = ConcurrentHashMap.newKeySet<String>()
        try {
            val futures = files.mapNotNull { f ->
                val tok = prep.res.tokens[f.file.fid.toString()] ?: return@mapNotNull null
                pool.submit {
                    if (cancelled) return@submit
                    try {
                        upload(prep.res.sessionId, f, tok)
                    } catch (e: Exception) {
                        if (!cancelled) failures += f.file.ad
                    }
                }
            }
            futures.forEach { try { it.get() } catch (_: Exception) { } }
        } finally { pool.shutdownNow() }
        if (cancelled) { postCancel(); return LsSendResult.Cancelled }
        if (failures.isNotEmpty()) { postCancel(); return LsSendResult.Failed(t("%1\$s dosya gönderilemedi", failures.size)) }
        return LsSendResult.Done
    }

    private sealed class Prep {
        class Ok(val res: LsPrepareResponse) : Prep()
        object Rejected : Prep()
        object Busy : Prep()
        object Pin : Prep()
        object Empty : Prep()
        class Error(val detail: String) : Prep()
    }

    private fun prepare(): Prep {
        val body = LsPrepare.encodeRequest(self, lsFiles()).toByteArray(Charsets.UTF_8)
        val c = conn(lsBaseUrl(device, "prepare-upload"))
        try {
            c.requestMethod = "POST"
            c.doOutput = true
            c.readTimeout = 130_000        // alici kullaniciya soruyor
            c.setRequestProperty("Content-Type", "application/json")
            c.setFixedLengthStreamingMode(body.size)
            c.outputStream.use { it.write(body) }
            return when (val code = c.responseCode) {
                200 -> try { Prep.Ok(LsPrepare.decodeResponse(c.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })) } catch (e: Exception) { Prep.Error(t("Yanıt anlaşılamadı")) }
                204 -> Prep.Empty
                401 -> Prep.Pin
                403 -> Prep.Rejected
                409 -> Prep.Busy
                else -> Prep.Error(t("Hata (%1\$s)", code))
            }
        } finally { conns -= c; try { c.disconnect() } catch (_: Exception) { } }
    }

    private fun upload(sid: String, f: LsSendFile, token: String) {
        val c = conn(lsBaseUrl(device, "upload", "sessionId=${lsEnc(sid)}&fileId=${lsEnc(f.file.fid.toString())}&token=${lsEnc(token)}"))
        try {
            c.requestMethod = "POST"
            c.doOutput = true
            c.readTimeout = 60_000
            c.setRequestProperty("Content-Type", f.file.tur)
            c.setFixedLengthStreamingMode(f.file.boyut)     // belleğe tamponlama yok
            val buf = ByteArray(256 * 1024)
            f.open().use { ins ->
                c.outputStream.use { out ->
                    while (true) {
                        if (cancelled) throw IOException("iptal")
                        val n = ins.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        onProgress(sent.addAndGet(n.toLong()))
                    }
                }
            }
            val code = c.responseCode
            if (code != 200) throw IOException("upload $code")
        } finally { conns -= c; try { c.disconnect() } catch (_: Exception) { } }
    }

    private fun postCancel() {
        val sid = sessionId ?: return
        val c = LsTls.open(lsBaseUrl(device, "cancel", "sessionId=${lsEnc(sid)}"), device.info.fingerprint)
        try {
            c.connectTimeout = 3_000; c.readTimeout = 3_000
            c.requestMethod = "POST"
            c.doOutput = true
            c.setFixedLengthStreamingMode(0)
            c.outputStream.close()
            c.responseCode
        } catch (_: Exception) { } finally { try { c.disconnect() } catch (_: Exception) { } }
    }
}
