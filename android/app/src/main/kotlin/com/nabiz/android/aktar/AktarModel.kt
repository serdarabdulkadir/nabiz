package com.nabiz.android.aktar

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.t
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.ui.Format

// Aktar gosterim modeli (saf Kotlin, JVM testli).

enum class TransferDir { OUT, IN }

enum class TransferStatus {
    /** Gelen teklif, kullanici Kabul et / Reddet bekleniyor. */
    OFFERED,
    /** Giden teklif, Mac yaniti bekleniyor. */
    WAITING,
    CONNECTING,
    ACTIVE,
    DONE,
    FAILED,
    REJECTED,
    CANCELLED,
}

data class TransferInfo(
    val aid: String,
    val dir: TransferDir,
    val peer: String,
    val files: List<AktarFile>,
    val status: TransferStatus,
    val doneBytes: Long = 0L,
    val speedBps: Long = 0L,
    val detail: String? = null,
    val startedAt: Long = 0L,
    val endedAt: Long = 0L,
    /** Biten gelen dosyalarin kayit konumlari (MediaStore uri / yol), `files` sirasiyla. */
    val locations: List<String> = emptyList(),
    /** LocalSend uzerinden mi (Nabiz <-> Nabiz degil). */
    val ls: Boolean = false,
    /** Kaynak cihaz glifi ("telefon" ya da bos = bilgisayar); kalici degil, yalniz baloncuk icin. */
    val glif: String = "",
) {
    val totalBytes: Long get() = files.sumOf { it.boyut }
    val running: Boolean get() = status == TransferStatus.WAITING || status == TransferStatus.CONNECTING || status == TransferStatus.ACTIVE
    val title: String get() = if (files.size == 1) files[0].ad else Ceviri.dosya(files.size)
    /** 0..100. */
    val percent: Int get() = if (totalBytes <= 0) (if (status == TransferStatus.DONE) 100 else 0) else (doneBytes * 100 / totalBytes).toInt().coerceIn(0, 100)
}

/** Aktar listesi gorunumu: aktif / onay bekleyenler ustte (sayilmaz), gerisi son 3; "Temizle" biten ve basarisizlari siler. */
object AktarListe {
    const val ILK = 3

    /** Calisan ya da onay bekleyen: listede hep gorunur, kisaltmaya girmez, temizlenmez. */
    fun oncelikli(t: TransferInfo): Boolean = t.running || t.status == TransferStatus.OFFERED

    fun gecmisSayisi(list: List<TransferInfo>): Int = list.count { !oncelikli(it) }

    fun gorunen(list: List<TransferInfo>, tumu: Boolean): List<TransferInfo> {
        val ust = list.filter { oncelikli(it) }
        val gecmis = list.filterNot { oncelikli(it) }
        return ust + if (tumu) gecmis else gecmis.take(ILK)
    }

    fun temizle(list: List<TransferInfo>): List<TransferInfo> = list.filter { oncelikli(it) }
}

/** Otomatik kabul karar tablosu (saf). */
enum class AktarKaynak { ESLESMIS_MAC, IZINLI_TARAYICI, LOCALSEND }

object AutoAccept {
    /**
     * Eslesmis Mac: `macOto` (varsayilan ACIK). Izinli tarayici: hep sormadan (izin zaten verilmis).
     * LocalSend: yabanci cihazlar yalniz `yabanciOto` (varsayilan KAPALI) aciksa.
     */
    fun karar(kaynak: AktarKaynak, macOto: Boolean, yabanciOto: Boolean): Boolean = when (kaynak) {
        AktarKaynak.ESLESMIS_MAC -> macOto
        AktarKaynak.IZINLI_TARAYICI -> true
        AktarKaynak.LOCALSEND -> yabanciOto
    }
}

object AktarText {
    /** Baloncuk ozeti: "3 fotoğraf · 24 MB". */
    fun ozet(files: List<AktarFile>): String {
        val n = files.size
        val ad = when {
            files.all { it.tur.startsWith("image/") } -> if (n == 1) t("1 fotoğraf") else t("%1\$s fotoğraf", n)
            files.all { it.tur.startsWith("video/") } -> if (n == 1) t("1 video") else t("%1\$s video", n)
            else -> Ceviri.dosya(n)
        }
        return ad + " · " + Format.size(files.sumOf { it.boyut })
    }

    /** "<Mac adi> N dosya gondermek istiyor". */
    fun offerTitle(peer: String, count: Int): String = t("%1\$s %2\$s dosya göndermek istiyor", peer, count)

    fun offerBody(files: List<AktarFile>): String {
        val names = files.take(3).joinToString(", ") { it.ad } + if (files.size > 3) t(" ve %1\$s dosya daha", files.size - 3) else ""
        return names + " · " + Format.size(files.sumOf { it.boyut })
    }

    fun statusLabel(s: TransferStatus): String = when (s) {
        TransferStatus.OFFERED -> t("Onay bekliyor")
        TransferStatus.WAITING -> t("Yanıt bekleniyor")
        TransferStatus.CONNECTING -> t("Bağlanıyor")
        TransferStatus.ACTIVE -> t("Sürüyor")
        TransferStatus.DONE -> t("Bitti")
        TransferStatus.FAILED -> t("Başarısız")
        TransferStatus.REJECTED -> t("Reddedildi")
        TransferStatus.CANCELLED -> t("İptal edildi")
    }

    /** Paylas sayfasi: "N öğe paylaş" ve "Orijinal kalite · boyut". */
    fun shareTitle(count: Int): String = t("%1\$s öğe paylaş", count)
    fun shareSub(totalBytes: Long?): String = t("Orijinal kalite") + (totalBytes?.takeIf { it > 0 }?.let { " · " + Format.size(it) } ?: "")

    val STRIPPED_WARNING: String get() =
        t("Galeri bu fotoğrafları bilgileri silinmiş olarak paylaştı. Orijinal için Nabız'dan seç ya da Galeri ayarında paylaşırken konum/bilgi kaldırmayı kapat.")
    val LOCATION_RATIONALE: String get() = t("Fotoğrafların konumu ve çekim bilgisi korunsun diye bir kez izin istenecek.")

    /** Ilerleme bildirimi basligi. */
    fun progressTitle(ti: TransferInfo): String =
        if (ti.dir == TransferDir.OUT) t("%1\$s %2\$s'e gönderiliyor", ti.title, ti.peer) else t("%1\$s alınıyor", ti.title)

    /** Sonuc bildirimi basligi. */
    fun resultTitle(ti: TransferInfo): String = when (ti.status) {
        TransferStatus.DONE -> if (ti.dir == TransferDir.OUT) t("%1\$s gönderildi", ti.title) else t("%1\$s alındı", ti.title)
        TransferStatus.FAILED -> t("%1\$s aktarılamadı", ti.title)
        else -> ti.title + " · " + statusLabel(ti.status)
    }

    fun rejectReason(neden: String?): String = when (neden) {
        "kapali" -> t("Mac'te Aktar kapalı")
        "yer_yok" -> t("Mac'te yeterli yer yok")
        else -> t("Mac reddetti")
    }

    /** Liste satiri alt metni: yon oku, es adi, boyut, hiz. */
    fun subtitle(ti: TransferInfo): String {
        val arrow = if (ti.dir == TransferDir.OUT) "↑" else "↓"
        val sb = StringBuilder("$arrow ${ti.peer}")
        when (ti.status) {
            TransferStatus.ACTIVE, TransferStatus.CONNECTING -> {
                sb.append(" · ").append(Format.size(ti.doneBytes)).append(" / ").append(Format.size(ti.totalBytes))
                if (ti.status == TransferStatus.ACTIVE && ti.speedBps > 0) sb.append(" · ").append(Format.rate(ti.speedBps))
            }
            else -> sb.append(" · ").append(Format.size(ti.totalBytes))
        }
        if (ti.ls) sb.append(" · LocalSend")
        ti.detail?.let { sb.append(" · ").append(it) }
        return sb.toString()
    }
}

/** Hiz olcer: en az 500 ms araliklarla ornekler, ussel ortalama (yumusatma). */
class SpeedMeter {
    private var lastAt = 0L
    private var lastBytes = 0L
    private var speed = 0.0

    /** `nowMs`: monoton ms; `bytes`: toplam ilerleme. Donen: bayt/sn. */
    fun update(nowMs: Long, bytes: Long): Long {
        if (lastAt == 0L) { lastAt = nowMs; lastBytes = bytes; return 0L }
        val dt = nowMs - lastAt
        if (dt < 500) return speed.toLong()
        val inst = (bytes - lastBytes).coerceAtLeast(0) * 1000.0 / dt
        speed = if (speed == 0.0) inst else speed * 0.6 + inst * 0.4
        lastAt = nowMs; lastBytes = bytes
        return speed.toLong()
    }
}
