package com.nabiz.android.aktar

import com.nabiz.android.dil.t
import com.nabiz.android.peer.AktarCodec
import com.nabiz.android.peer.Fields
import com.nabiz.android.peer.PeerJson
import java.io.File

/** "Son aktarimlar" kaliciligi: uygulama ici kucuk JSON dosyasi, en cok 50 kayit. */
object AktarHistoryCodec {
    const val MAX = 50
    val INTERRUPTED: String get() = t("Yarıda kaldı")

    fun encode(list: List<TransferInfo>): String = PeerJson.write(
        mapOf("v" to 1, "kayitlar" to list.take(MAX).map { t ->
            hashMapOf<String, Any?>(
                "aid" to t.aid, "yon" to t.dir.name, "es" to t.peer, "dosyalar" to t.files.map { AktarCodec.fileMap(it) },
                "durum" to t.status.name, "bayt" to t.doneBytes, "baslangic" to t.startedAt, "bitis" to t.endedAt,
                "konumlar" to t.locations, "ls" to t.ls, "ayrinti" to t.detail,
            )
        }),
    )

    /** Bozuk girdiler atlanir; bitmemis (calisan / onay bekleyen) kayitlar "Yarıda kaldı" olur. */
    fun decode(text: String): List<TransferInfo> {
        val root = try { PeerJson.parse(text) as? Map<*, *> } catch (_: Exception) { null } ?: return emptyList()
        val out = ArrayList<TransferInfo>()
        for (e in Fields(root).listOpt("kayitlar").orEmpty()) {
            try {
                val f = Fields(e as? Map<*, *> ?: continue)
                var st = TransferStatus.valueOf(f.str("durum"))
                var detail = f.strOpt("ayrinti")
                val started = f.longOpt("baslangic") ?: 0L
                var ended = f.longOpt("bitis") ?: 0L
                if (st == TransferStatus.WAITING || st == TransferStatus.CONNECTING || st == TransferStatus.ACTIVE || st == TransferStatus.OFFERED) {
                    st = TransferStatus.FAILED; detail = INTERRUPTED
                    if (ended == 0L) ended = started
                }
                out += TransferInfo(
                    aid = f.str("aid"), dir = TransferDir.valueOf(f.str("yon")), peer = f.str("es"),
                    files = AktarCodec.files(f.listOpt("dosyalar")), status = st, doneBytes = f.longOpt("bayt") ?: 0L,
                    detail = detail, startedAt = started, endedAt = ended,
                    locations = f.listOpt("konumlar").orEmpty().mapNotNull { it as? String },
                    ls = f.boolOpt("ls"),
                )
            } catch (_: Exception) { }
        }
        return out.take(MAX)
    }
}

class AktarHistoryStore(private val file: File) {
    fun load(): List<TransferInfo> = try { if (file.isFile) AktarHistoryCodec.decode(file.readText()) else emptyList() } catch (_: Exception) { emptyList() }

    /** Once gecici dosyaya yazilir, sonra yerine tasinir (yarim dosya kalmaz). */
    @Synchronized fun save(list: List<TransferInfo>) {
        try {
            val tmp = File(file.parentFile, file.name + ".tmp")
            tmp.writeText(AktarHistoryCodec.encode(list))
            if (!tmp.renameTo(file)) { file.writeText(tmp.readText()); tmp.delete() }
        } catch (_: Exception) { }
    }
}
