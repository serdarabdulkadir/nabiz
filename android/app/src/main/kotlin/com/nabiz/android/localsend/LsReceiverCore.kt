package com.nabiz.android.localsend

import com.nabiz.android.dil.t
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarSpace
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.PeerProtocolException
import com.nabiz.android.peer.toHexLower
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Semaphore

enum class LsEnd { DONE, FAILED, CANCELLED }

/** Alici olaylari (arayuze/aktarim listesine). Hepsi sunucu is parcaciklarindan cagrilir. */
interface LsReceiveEvents {
    /** Kullaniciya sorulacak teklif; kabul icin true. Kullanici cevap verene (ya da zaman asimina) dek bloklar. */
    fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>): Boolean
    fun progress(sessionId: String, doneBytes: Long)
    fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>)
}

/**
 * LocalSend alici mantigi (HTTP'den bagimsiz, JVM testli): prepare-upload / upload / cancel / info / register.
 * Ayni anda tek oturum (409). Govde AKISLA `AktarStorage`'a yazilir (bellek sismez).
 */
class LsReceiverCore(
    private val self: () -> LsInfo,
    private val storage: AktarStorage,
    private val events: LsReceiveEvents,
    private val onRegister: (LsInfo, String) -> Unit = { _, _ -> },
    private val now: () -> Long = System::currentTimeMillis,
    private val idleMs: Long = 5 * 60_000L,
    /** Gelen prepare-upload: IP basina dakikada en cok 6 (asiminda 429). */
    private val prepareLimit: LsCountLimit = LsCountLimit(6, 60_000),
) {
    private class Session(val id: String, val ip: String, val files: Map<String, LsFile>, val fids: Map<String, Int>, val sender: LsInfo) {
        @Volatile var tokens: Map<String, String> = emptyMap()
        val written = ConcurrentHashMap<String, Long>()
        val locations = ConcurrentHashMap<String, String>()
        val partials = ConcurrentHashMap<String, AktarPartial>()
        val active = ConcurrentHashMap.newKeySet<String>()
        @Volatile var cancelled = false
        @Volatile var lastActivity = 0L
        @Volatile var open = false          // kullanici kabul etti
        fun doneCount() = locations.size
    }

    private val lock = Any()
    @Volatile private var session: Session? = null
    private val rnd = SecureRandom()
    /** Ayni anda ayristirilan prepare-upload govdesi (her biri 8 MB'a kadar: bellek siniri). */
    private val bodySlots = Semaphore(2)

    private fun token(): String { val b = ByteArray(16); rnd.nextBytes(b); return b.toHexLower() }

    /** `refused`: istek duz HTTP ve "yalniz sifreli" acik. Onay / govde beklenirken de yeniden sorulur. */
    fun handle(req: LsHttpRequest, body: InputStream, remoteIp: String, refused: () -> Boolean = { false }): LsHttpResponse = try {
        when {
            refused() -> refuse(req, remoteIp)
            req.path == "$LS_API/info" && req.method == "GET" -> LsHttpResponse.json(200, LsJson.encodeInfo(self()))
            req.path == "$LS_API/register" && req.method == "POST" -> register(body, remoteIp)
            req.path == "$LS_API/prepare-upload" && req.method == "POST" -> prepare(body, remoteIp, refused)
            req.path == "$LS_API/upload" && req.method == "POST" -> upload(req, body, remoteIp, refused)
            req.path == "$LS_API/cancel" && req.method == "POST" -> cancel(req, remoteIp)
            else -> LsHttpResponse.error(404, t("Bulunamadı"))
        }
    } catch (e: PeerProtocolException) {
        LsHttpResponse.error(400, t("Geçersiz istek"))
    }

    /** Reddedilen istek acik oturumun sahibinden geliyorsa (upload / cancel) oturum hemen birakilir: 409 takilmasin. */
    private fun refuse(req: LsHttpRequest, ip: String): LsHttpResponse {
        val s = session
        if (s != null && s.open && s.ip == ip && req.query["sessionId"] == s.id) {
            val owner = req.path == "$LS_API/cancel" ||
                (req.path == "$LS_API/upload" && s.tokens[req.query["fileId"]] == req.query["token"] && req.query["token"] != null)
            if (owner) synchronized(lock) { endLocked(s, LsEnd.FAILED, PLAIN_REFUSED) }
        }
        return plainRefusal()
    }

    private fun register(body: InputStream, ip: String): LsHttpResponse {
        val (info, _) = LsJson.decodeInfoText(LsHttp.readText(body, 64 * 1024))
        onRegister(info, ip)
        return LsHttpResponse.json(200, LsJson.encodeInfo(self()))
    }

    private fun busy(s: Session) = !s.active.isEmpty() || now() - s.lastActivity < idleMs

    private fun busyResponse() = LsHttpResponse.error(409, t("Başka bir aktarım sürüyor"))

    private fun prepare(body: InputStream, ip: String, refused: () -> Boolean): LsHttpResponse {
        if (!prepareLimit.allow(now(), ip)) return LsHttpResponse.error(429, t("Çok fazla istek"))
        // Mesgulken govde hic okunmaz / ayristirilmaz.
        if (synchronized(lock) { session?.let { busy(it) } == true }) return busyResponse()
        if (!bodySlots.tryAcquire()) return busyResponse()
        val req = try {
            LsPrepare.decodeRequest(LsHttp.readText(body, 8 * 1024 * 1024))
        } finally {
            bodySlots.release()
        }
        if (req.files.isEmpty()) return LsHttpResponse(204)
        if (req.files.size > MAX_FILES) return LsHttpResponse.error(400, t("Çok fazla dosya"))
        // Boyut toplami Long tasmasiyla eksiye donup yer kontrolunu gecmesin.
        val total = try { req.files.fold(0L) { a, f -> Math.addExact(a, f.size) } } catch (_: ArithmeticException) {
            return LsHttpResponse.error(400, t("Geçersiz boyut"))
        }
        val sid = UUID.randomUUID().toString()
        val fids = req.files.withIndex().associate { (i, f) -> f.id to i }
        val s = Session(sid, ip, req.files.associateBy { it.id }, fids, req.info)
        synchronized(lock) {
            val cur = session
            if (cur != null) {
                if (busy(cur)) return busyResponse()
                endLocked(cur, LsEnd.FAILED, t("Yarıda kaldı"))
            }
            session = s
            s.lastActivity = now()
        }
        if (!AktarSpace.enough(total, storage.freeBytes())) {
            release(s)
            return LsHttpResponse.error(500, t("Yeterli yer yok"))
        }
        val files = req.files.map { f -> AktarFile(fids.getValue(f.id), f.fileName, f.size, f.fileType, f.modifiedSec) }
        val ok = try { events.ask(sid, req.info, ip, files) } catch (_: Exception) { false }
        if (!ok || s.cancelled) { release(s); return LsHttpResponse.error(403, t("Reddedildi")) }
        if (refused()) {            // onay beklerken "yalniz sifreli" acildi: token verilmez
            release(s)
            events.finished(sid, LsEnd.FAILED, PLAIN_REFUSED, emptyList())
            return plainRefusal()
        }
        s.tokens = req.files.associate { it.id to token() }
        s.lastActivity = now()
        s.open = true
        return LsHttpResponse.json(200, LsPrepare.encodeResponse(sid, s.tokens))
    }

    private fun release(s: Session) = synchronized(lock) { if (session === s) session = null }

    private fun upload(req: LsHttpRequest, body: InputStream, ip: String, refused: () -> Boolean): LsHttpResponse {
        val sid = req.query["sessionId"]; val fileId = req.query["fileId"]; val tok = req.query["token"]
        if (sid.isNullOrEmpty() || fileId.isNullOrEmpty() || tok.isNullOrEmpty()) return LsHttpResponse.error(400, t("Eksik parametre"))
        val s = session
        if (s == null || s.id != sid || !s.open || s.ip != ip || s.tokens[fileId] != tok) return LsHttpResponse.error(403, t("Geçersiz token"))
        val lf = s.files[fileId] ?: return LsHttpResponse.error(403, t("Geçersiz dosya"))
        if (s.locations.containsKey(fileId) || !s.active.add(fileId)) return LsHttpResponse.error(409, t("Dosya zaten alınıyor"))
        val partial = s.partials.getOrPut(fileId) {
            storage.partial(s.id, AktarFile(s.fids.getValue(fileId), lf.fileName, lf.size, lf.fileType, lf.modifiedSec))
        }
        try {
            if (partial.length > 0) partial.reset()
            val md = MessageDigest.getInstance("SHA-256")
            var n = 0L
            partial.openAppend().use { out ->
                val buf = ByteArray(256 * 1024)
                while (true) {
                    if (s.cancelled) throw IOException("iptal")
                    val r = body.read(buf)
                    if (r < 0) break
                    if (refused()) throw PlainRefused()
                    out.write(buf, 0, r)
                    md.update(buf, 0, r)
                    n += r
                    if (n > lf.size) throw IOException("boyut asildi")
                    s.written[fileId] = n
                    s.lastActivity = now()
                    events.progress(s.id, s.written.values.sum() + s.locations.keys.sumOf { s.files.getValue(it).size })
                }
            }
            if (n != lf.size) { partial.discard(); s.written.remove(fileId); return LsHttpResponse.error(400, t("Boyut uyuşmuyor")) }
            val want = lf.sha256
            if (want != null && want != md.digest().toHexLower()) {
                partial.discard(); s.written.remove(fileId)
                return LsHttpResponse.error(422, t("SHA-256 uyuşmuyor"))
            }
            if (refused()) throw PlainRefused()
            s.locations[fileId] = partial.commit()
            s.written.remove(fileId)
            s.lastActivity = now()
            events.progress(s.id, s.locations.keys.sumOf { s.files.getValue(it).size } + s.written.values.sum())
            if (s.doneCount() == s.files.size) synchronized(lock) { endLocked(s, LsEnd.DONE, null) }
            return LsHttpResponse(200)
        } catch (e: IOException) {
            try { partial.discard() } catch (_: Exception) { }
            s.written.remove(fileId)
            if (e is PlainRefused) {
                synchronized(lock) { endLocked(s, LsEnd.FAILED, PLAIN_REFUSED) }
                return plainRefusal()
            }
            if (s.cancelled) return LsHttpResponse.error(409, t("İptal edildi"))
            return LsHttpResponse.error(500, t("Alınamadı"))
        } finally {
            s.active.remove(fileId)
        }
    }

    private fun cancel(req: LsHttpRequest, ip: String): LsHttpResponse {
        val s = session ?: return LsHttpResponse(200)
        val sid = req.query["sessionId"]
        if (!sid.isNullOrEmpty() && sid != s.id) return LsHttpResponse(200)
        if (s.ip != ip) return LsHttpResponse.error(403, t("Geçersiz istemci"))
        synchronized(lock) { endLocked(s, LsEnd.CANCELLED, t("Gönderen iptal etti")) }
        return LsHttpResponse(200)
    }

    /** Kullanici (alici) vazgecti. */
    fun cancelByUser(sessionId: String) {
        val s = session ?: return
        if (s.id != sessionId) return
        synchronized(lock) { endLocked(s, LsEnd.CANCELLED, null) }
    }

    /** Askida (kullaniciya sorulurken) bekleyen oturum iptali icin: sorgu sonucu false doner. */
    fun abortPending(sessionId: String) {
        val s = session ?: return
        if (s.id == sessionId && !s.open) s.cancelled = true
    }

    /** Duran oturumu temizler (sunucu kapanirken / zaman asimi). */
    fun reap() {
        val s = session ?: return
        if (s.open && s.active.isEmpty() && now() - s.lastActivity > idleMs) synchronized(lock) { endLocked(s, LsEnd.FAILED, t("Yarıda kaldı")) }
    }

    fun shutdown() {
        val s = session ?: return
        synchronized(lock) { endLocked(s, LsEnd.CANCELLED, t("Durduruldu")) }
    }

    val hasSession: Boolean get() = session != null

    private fun endLocked(s: Session, end: LsEnd, detail: String?) {
        if (session !== s) return
        session = null
        s.cancelled = true
        if (end != LsEnd.DONE) {
            for ((fid, p) in s.partials) if (!s.locations.containsKey(fid)) try { p.discard() } catch (_: Exception) { }
        }
        val locs = s.fids.entries.sortedBy { it.value }.mapNotNull { s.locations[it.key] }
        if (s.open || end == LsEnd.DONE) events.finished(s.id, end, detail, locs)
    }

    private class PlainRefused : IOException("sifresiz baglanti reddedildi")

    companion object {
        private val PLAIN_REFUSED: String get() = t("Şifresiz bağlantı reddedildi")
        /** Tek teklifte en cok dosya (8 MB govde siniri icinde sayi da sinirli). */
        const val MAX_FILES = 10_000

        /** "Yalniz sifreli" acikken duz HTTP yaniti. */
        fun plainRefusal(): LsHttpResponse = LsHttpResponse.error(403, t("Yalnız şifreli bağlantı kabul ediliyor"))
    }
}
