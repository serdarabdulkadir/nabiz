package com.nabiz.android.localsend

import com.nabiz.android.dil.t
import com.nabiz.android.peer.Fields
import com.nabiz.android.peer.PeerJson
import com.nabiz.android.peer.PeerProtocolException
import java.time.Instant
import java.time.OffsetDateTime

// LocalSend protokol v2 JSON modelleri (saf Kotlin, JVM testli). Ayrinti: LocalSend protocol README v2.2.

const val LS_PORT = 53317
const val LS_GROUP = "224.0.0.167"
const val LS_API = "/api/localsend/v2"

/** Cihaz bilgisi (duyuru, /register, /info ve prepare-upload `info`). */
data class LsInfo(
    val alias: String,
    val fingerprint: String,
    val version: String = "2.0",
    val deviceModel: String? = null,
    val deviceType: String? = null,
    val port: Int = LS_PORT,
    val protocol: String = "http",
    val download: Boolean = false,
    /** Nabiz cihazId'si (bilinmeyen ek alan; resmi LocalSend yok sayar). Nabiz oturumundaki es ile cift gorunmeyi onler. */
    val nabizId: String? = null,
)

/** Listedeki cihaz: bilgi + adres + son gorulme. */
data class LsDevice(val info: LsInfo, val ip: String, val lastSeen: Long) {
    val id: String get() = info.fingerprint
    val alias: String get() = info.alias
}

object LsJson {
    /** `announce`: yalniz coklu yayinda yazilir (null: hic yazilmaz). */
    fun infoMap(i: LsInfo, announce: Boolean? = null): Map<String, Any?> {
        val m = hashMapOf<String, Any?>(
            "alias" to i.alias, "version" to i.version, "fingerprint" to i.fingerprint,
            "port" to i.port, "protocol" to i.protocol, "download" to i.download,
        )
        i.deviceModel?.let { m["deviceModel"] = it }
        i.deviceType?.let { m["deviceType"] = it }
        i.nabizId?.let { m["nabizId"] = it }
        if (announce != null) m["announce"] = announce
        return m
    }

    fun encodeInfo(i: LsInfo, announce: Boolean? = null): String = PeerJson.write(infoMap(i, announce))

    fun decodeInfo(m: Map<*, *>): LsInfo {
        val f = Fields(m)
        val port = f.longOpt("port")?.takeIf { it in 1..65535 }?.toInt() ?: LS_PORT
        return LsInfo(
            alias = f.str("alias").take(64),
            fingerprint = f.str("fingerprint"),
            version = f.strOpt("version") ?: "2.0",
            deviceModel = f.strOpt("deviceModel"),
            deviceType = f.strOpt("deviceType"),
            port = port,
            protocol = if (f.strOpt("protocol") == "http") "http" else "https",
            download = f.boolOpt("download"),
            nabizId = f.strOpt("nabizId")?.takeIf { it.isNotBlank() },
        )
    }

    /** Bozuk JSON: PeerProtocolException. Duyuru ise ikinci deger `announce`. */
    fun decodeInfoText(text: String): Pair<LsInfo, Boolean?> {
        val root = PeerJson.parse(text) as? Map<*, *> ?: throw PeerProtocolException("bilgi nesne degil")
        return decodeInfo(root) to (root["announce"] as? Boolean)
    }
}

/** prepare-upload dosya girdisi. `modifiedSec`: metadata.modified (epoch sn). */
data class LsFile(
    val id: String,
    val fileName: String,
    val size: Long,
    val fileType: String = "application/octet-stream",
    val sha256: String? = null,
    val modifiedSec: Long? = null,
)

data class LsPrepareRequest(val info: LsInfo, val files: List<LsFile>)
data class LsPrepareResponse(val sessionId: String, val tokens: Map<String, String>)

object LsPrepare {
    fun encodeRequest(info: LsInfo, files: List<LsFile>): String {
        val fm = LinkedHashMap<String, Any?>()
        for (f in files) {
            val m = hashMapOf<String, Any?>("id" to f.id, "fileName" to f.fileName, "size" to f.size, "fileType" to f.fileType)
            f.sha256?.let { m["sha256"] = it }
            f.modifiedSec?.let { m["metadata"] = mapOf("modified" to Instant.ofEpochSecond(it).toString()) }
            fm[f.id] = m
        }
        return PeerJson.write(mapOf("info" to LsJson.infoMap(info), "files" to fm))
    }

    /** Bozuk / eksik alan: PeerProtocolException (400). */
    fun decodeRequest(text: String): LsPrepareRequest {
        val root = PeerJson.parse(text) as? Map<*, *> ?: throw PeerProtocolException("istek nesne degil")
        val info = LsJson.decodeInfo(Fields(root).map("info"))
        val files = ArrayList<LsFile>()
        for ((k, v) in Fields(root).map("files")) {
            val m = v as? Map<*, *> ?: throw PeerProtocolException("dosya nesne degil")
            val f = Fields(m)
            val id = f.strOpt("id") ?: (k as? String) ?: throw PeerProtocolException("dosya kimligi yok")
            val size = f.long("size")
            if (size < 0) throw PeerProtocolException("boyut negatif")
            val type = f.strOpt("fileType")?.takeIf { it.contains('/') } ?: "application/octet-stream"
            files += LsFile(
                id, f.str("fileName"), size, type,
                f.strOpt("sha256")?.takeIf { it.isNotBlank() }?.lowercase(),
                f.mapOpt("metadata")?.let { parseIso(it["modified"] as? String) },
            )
        }
        return LsPrepareRequest(info, files)
    }

    fun encodeResponse(sessionId: String, tokens: Map<String, String>): String =
        PeerJson.write(mapOf("sessionId" to sessionId, "files" to tokens))

    fun decodeResponse(text: String): LsPrepareResponse {
        val root = PeerJson.parse(text) as? Map<*, *> ?: throw PeerProtocolException("yanit nesne degil")
        val f = Fields(root)
        val tokens = LinkedHashMap<String, String>()
        for ((k, v) in f.map("files")) {
            if (k is String && v is String) tokens[k] = v
        }
        return LsPrepareResponse(f.str("sessionId"), tokens)
    }

    /** ISO-8601 -> epoch sn; gecersiz/eski (<=0) tarih null. */
    fun parseIso(s: String?): Long? {
        if (s.isNullOrBlank()) return null
        val sec = try { Instant.parse(s).epochSecond } catch (_: Exception) {
            try { OffsetDateTime.parse(s).toEpochSecond() } catch (_: Exception) { return null }
        }
        return sec.takeIf { it > 0 }
    }
}

/**
 * Gorulen cihaz listesi: 60 sn gorulmeyen duser, en cok `maxDevices` cihaz. Kendi parmak izi eklenmez. Parmak izi
 * buyuk/kucuk harf duyarsiz. Canli bir https kaydi ayni parmak izli http bilgisiyle ezilmez (protokol dusurme).
 */
class LsDeviceList(selfFingerprint: String, private val ttlMs: Long = 60_000, private val maxDevices: Int = 64) {
    private val map = LinkedHashMap<String, LsDevice>()

    /** Kendi parmak izimiz (sertifika hazir olunca belli olur). */
    @Volatile var selfFingerprint: String = selfFingerprint

    @Synchronized fun seen(info: LsInfo, ip: String, now: Long): Boolean {
        if (info.fingerprint.equals(selfFingerprint, ignoreCase = true)) return false
        val key = info.fingerprint.lowercase()
        val old = map[key]
        // Adres, port, protokol korunur; lastSeen de tazelenmez.
        if (old != null && old.info.protocol == "https" && info.protocol != "https" && now - old.lastSeen <= ttlMs) return false
        if (old == null && map.size >= maxDevices) {
            prune(now)
            if (map.size >= maxDevices) return false
        }
        map[key] = LsDevice(info, ip, now)
        return old == null || old.info.protocol != info.protocol    // liste yeniden yayinlanmali
    }

    /** Suresi dolanlari atar; liste degistiyse true. */
    @Synchronized fun prune(now: Long): Boolean = map.values.removeAll { now - it.lastSeen > ttlMs }

    @Synchronized fun snapshot(): List<LsDevice> = map.values.sortedBy { it.alias.lowercase() }

    @Synchronized fun clear() = map.clear()

    @Synchronized fun get(id: String): LsDevice? = map[id.lowercase()]
}

/** Kisa sureli hiz siniri: anahtarlardan biri `windowMs` icinde gecmisse izin yok. Anahtar sayisi sinirli. */
class LsRateLimit(private val windowMs: Long = 5_000, private val maxKeys: Int = 256) {
    private val last = HashMap<String, Long>()

    @Synchronized fun allow(now: Long, vararg keys: String): Boolean {
        last.values.removeAll { now - it >= windowMs }
        if (keys.any { it in last } || last.size + keys.size > maxKeys) return false
        keys.forEach { last[it] = now }
        return true
    }
}

/** Kayan pencere sayac siniri: anahtar basina `windowMs` icinde en cok `max` izin. Anahtar sayisi sinirli (asinca izin yok). */
class LsCountLimit(private val max: Int = 6, private val windowMs: Long = 60_000, private val maxKeys: Int = 256) {
    private val hits = HashMap<String, ArrayDeque<Long>>()

    @Synchronized fun allow(now: Long, key: String): Boolean {
        val it = hits.values.iterator()
        while (it.hasNext()) {
            val q = it.next()
            while (q.isNotEmpty() && now - q.first() >= windowMs) q.removeFirst()
            if (q.isEmpty()) it.remove()
        }
        val q = hits[key] ?: run {
            if (hits.size >= maxKeys) return false
            ArrayDeque<Long>().also { hits[key] = it }
        }
        if (q.size >= max) return false
        q.addLast(now)
        return true
    }
}

/** Aktif Nabiz oturumundaki es: cihazId, IP ve ad. */
data class LsPeer(val id: String?, val ip: String?, val alias: String?)

object LsVisible {
    /**
     * Aktif Nabiz oturumundaki esin LocalSend girdisini gizler (cift avatar). `peer == null` (oturum yok): hepsi gorunur.
     * Eslesme: nabizId == es cihazId; nabizId yoksa IP ve ad ayni.
     */
    fun filter(devices: List<LsDevice>, peer: LsPeer?): List<LsDevice> {
        if (peer == null) return devices
        return devices.filterNot { d ->
            val nid = d.info.nabizId
            if (nid != null) peer.id != null && nid == peer.id
            else peer.ip != null && d.ip == peer.ip && peer.alias != null && d.alias == peer.alias
        }
    }
}

object LsText {
    /** Cihaz alt yazisi. */
    fun typeLabel(protocol: String): String = if (protocol == "https") "LocalSend" else t("LocalSend · şifresiz")

    /** deviceType -> avatar glifi: mobile | desktop (digerleri genel). */
    fun glyph(deviceType: String?): String = when (deviceType) {
        "mobile" -> "mobile"
        "desktop", "web", "headless", "server" -> "desktop"
        else -> "desktop"
    }
}

/** Yalniz READY (aktif) oturumda es doner; yoksa null (LocalSend girdileri gorunur kalir). */
fun com.nabiz.android.peer.LinkState.lsPeer(): LsPeer? =
    if (phase == com.nabiz.android.peer.LinkPhase.READY) LsPeer(peerId, peerHost, macName) else null
