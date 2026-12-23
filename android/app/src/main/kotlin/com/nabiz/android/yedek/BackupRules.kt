package com.nabiz.android.yedek

import com.nabiz.android.dil.t

/** Imlec: son yedeklenen ogenin (DATE_ADDED sn, _ID). Sirali (date_added, _id) cifti; yeniden kurulumda baslangic secimi sorulur. */
data class BackupCursor(val dateAdded: Long, val id: Long) {
    companion object { val ZERO = BackupCursor(0, 0) }
}

data class BackupItem(
    val id: Long, val video: Boolean, val name: String, val dateAdded: Long,
    val size: Long = 0, val modified: Long = 0, val album: String = "",
)

/** Atlanan (3 denemede gonderilemeyen) oge. */
data class SkippedItem(val sig: String, val name: String, val attempts: Int)

/** Gonderilmis imzalar + deneme sayaci deposu (SQLite: [BackupLedger]; testte bellek). */
interface SentStore {
    fun isSent(sig: String): Boolean
    fun markSent(sigs: Collection<String>)
    fun attempts(sig: String): Int
    /** Basarisiz denemeyi sayar, yeni sayiyi doner. */
    fun recordFailure(sig: String, name: String): Int
    fun skipped(): List<SkippedItem>
}

/** Foto yedekleme saf kurallari (bolum 19.2), JVM testli. */
object BackupRules {
    /** Bir teklifteki en cok dosya. */
    const val BATCH = 50
    const val IMAGE = 1
    const val VIDEO = 3

    /** Deneme sayisi bu degere ulasan oge atlanir. */
    const val MAX_ATTEMPTS = 3
    /** MediaStore BUCKET_DISPLAY_NAME varsayilanlari (Kamera + Ekran goruntuleri). */
    val DEFAULT_ALBUMS: Set<String> = setOf("Camera", "Screenshots")

    /** Album secimi GENISLEDI mi (Tumu'ne gecis ya da kumeye yeni album); daralma ya da ayni secim false. */
    fun selectionWidened(oldAll: Boolean, oldSet: Set<String>, newAll: Boolean, newSet: Set<String>): Boolean = when {
        oldAll -> false
        newAll -> true
        else -> !oldSet.containsAll(newSet)
    }

    /** Albume gore SQL parcasi; [albums] null = Tumu (kosul yok). Bos kume hicbir seyi eslemez. */
    fun albumClause(albums: Set<String>?): Pair<String, List<String>> = when {
        albums == null -> "" to emptyList()
        albums.isEmpty() -> " AND 0" to emptyList()
        else -> " AND bucket_display_name IN (${albums.sorted().joinToString(",") { "?" }})" to albums.sorted()
    }

    /** Bellekte album suzgeci (clause ile ayni anlam). */
    fun inAlbums(item: BackupItem, albums: Set<String>?): Boolean = albums == null || item.album in albums

    /** MediaStore secimi: imlecten SONRAKI ogeler (date_added, _id) siralamasinda. */
    fun selection(cursor: BackupCursor, videos: Boolean, albums: Set<String>? = null): Pair<String, Array<String>> {
        val types = if (videos) "$IMAGE, $VIDEO" else "$IMAGE"
        val (clause, extra) = albumClause(albums)
        return "media_type IN ($types) AND (date_added > ? OR (date_added = ? AND _id > ?))$clause" to
            (listOf(cursor.dateAdded.toString(), cursor.dateAdded.toString(), cursor.id.toString()) + extra).toTypedArray()
    }

    /** Tum uygun ogeler (imlecten bagimsiz) sayisi icin secim ve argumanlari. */
    fun totalSelection(videos: Boolean, albums: Set<String>? = null): Pair<String, Array<String>> {
        val (clause, extra) = albumClause(albums)
        return "media_type IN (${if (videos) "$IMAGE, $VIDEO" else "$IMAGE"})$clause" to extra.toTypedArray()
    }

    /** Yinelenen onleme imzasi: _ID + boyut + DATE_MODIFIED. */
    fun signature(i: BackupItem): String = "${i.id}:${i.size}:${i.modified}"

    /** Gonderilecekler: imzasi kayitli olanlar ve 3 denemeyi dolduranlar elenir. */
    fun pending(items: List<BackupItem>, store: SentStore): List<BackupItem> =
        items.filter { val s = signature(it); !store.isSent(s) && store.attempts(s) < MAX_ATTEMPTS }

    /** Bir partinin gonderimi sonucu: basarili -> imzalar kaydedilir; degilse her oge icin deneme sayilir. */
    fun record(store: SentStore, batch: List<BackupItem>, ok: Boolean) {
        if (ok) store.markSent(batch.map { signature(it) })
        else batch.forEach { store.recordFailure(signature(it), it.name) }
    }

    /** Albüm adı gösterimi: sistem adları seçili dilde. */
    fun albumLabel(a: String): String = when (a) { "Camera" -> t("Kamera"); "Screenshots" -> t("Ekran görüntüleri"); else -> a }

    fun albumSummary(sel: Set<String>): String =
        if (sel.isEmpty()) t("Seçili albüm yok") else sel.sorted().joinToString(", ") { albumLabel(it) }

    /** Dialog listesi: cihaz albumleri + secili ama cihazda artik gorunmeyenler, alfabetik; Camera/Screenshots basta. */
    fun albumChoices(device: List<String>, sel: Set<String>): List<String> =
        (device + sel + DEFAULT_ALBUMS.filter { it in device }).distinct().sortedWith(
            compareBy({ if (it in DEFAULT_ALBUMS) 0 else 1 }, { it.lowercase() }),
        )

    /** Ana ekran: "Atlanan 2" (0 ise null). */
    fun skippedLabel(n: Int): String? = if (n > 0) t("Atlanan %1\$s", n) else null

    /** Ilerleme: "3/12". */
    fun progressLabel(done: Int, count: Int): String = "$done/$count"

    fun isAfter(item: BackupItem, c: BackupCursor): Boolean =
        item.dateAdded > c.dateAdded || (item.dateAdded == c.dateAdded && item.id > c.id)

    /** Eskiden yeniye sirali ogeleri en cok [size]'lik tekliflere boler. */
    fun batches(items: List<BackupItem>, size: Int = BATCH): List<List<BackupItem>> = items.chunked(size.coerceAtLeast(1))

    /** Basarili partiden sonra imlec: partinin son ogesi (liste eskiden yeniye sirali); imlec geri gitmez. */
    fun advance(c: BackupCursor, batch: List<BackupItem>): BackupCursor {
        val last = batch.lastOrNull() ?: return c
        val n = BackupCursor(last.dateAdded, last.id)
        return if (n.dateAdded > c.dateAdded || (n.dateAdded == c.dateAdded && n.id > c.id)) n else c
    }

    /** Ilk acilis: "Tumunu yedekle" -> bastan; "Bugunden itibaren" -> su anki en yeni oge (yalniz sonrasi yedeklenir). */
    fun initialCursor(all: Boolean, newest: BackupCursor?): BackupCursor = if (all) BackupCursor.ZERO else newest ?: BackupCursor.ZERO

    /** Ana ekran satiri: "Son yedek · 5 dk önce · 12 bekliyor". */
    fun statusLine(pending: Int, lastSec: Long?, nowSec: Long): String {
        val rel = if (lastSec == null || lastSec <= 0) t("henüz yok") else relative(nowSec - lastSec)
        return t("Son yedek · %1\$s · %2\$s bekliyor", rel, pending)
    }

    fun relative(diffSec: Long): String {
        val s = diffSec.coerceAtLeast(0)
        return when {
            s < 60 -> t("az önce")
            s < 3600 -> t("%1\$s dk önce", s / 60)
            s < 86400 -> t("%1\$s sa önce", s / 3600)
            else -> t("%1\$s gün önce", s / 86400)
        }
    }
}
