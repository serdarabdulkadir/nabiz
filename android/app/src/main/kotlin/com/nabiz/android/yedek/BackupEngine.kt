package com.nabiz.android.yedek

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.nabiz.android.NabizApp
import com.nabiz.android.aktar.AktarFiles
import com.nabiz.android.aktar.AktarOriginal
import com.nabiz.android.aktar.MediaRepo
import com.nabiz.android.peer.AktarFile
import java.util.concurrent.TimeUnit

/** Foto yedekleme zamanlayici: WorkManager periyodik 15 dk, kisitlar: olculmeyen ag (+ "Yalniz sarjdayken" aciksa sarj). */
object BackupScheduler {
    private const val UNIQUE = "nabiz-yedek"
    private const val ONCE = "nabiz-yedek-simdi"

    private fun constraints(onlyCharging: Boolean) = Constraints.Builder()
        .setRequiredNetworkType(NetworkType.UNMETERED)
        .setRequiresCharging(onlyCharging)
        .build()

    /** Ayar degisince (acik/kapali, sarj secenegi) cagrilir; kapaliysa isler iptal edilir. */
    fun apply(ctx: Context, s: BackupSettings) {
        val wm = WorkManager.getInstance(ctx.applicationContext)
        if (!s.enabled.value) { wm.cancelUniqueWork(UNIQUE); wm.cancelUniqueWork(ONCE); return }
        val c = constraints(s.onlyCharging.value)
        wm.enqueueUniquePeriodicWork(
            UNIQUE, ExistingPeriodicWorkPolicy.UPDATE,
            PeriodicWorkRequestBuilder<BackupWorker>(15, TimeUnit.MINUTES).setConstraints(c).build(),
        )
        // Acilista beklemeden bir tur (ayni kisitlarla).
        wm.enqueueUniqueWork(ONCE, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<BackupWorker>().setConstraints(c).build())
    }
}

class BackupWorker(ctx: Context, params: WorkerParameters) : CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        BackupEngine(applicationContext as NabizApp).runOnce { isStopped }
        return Result.success()
    }
}

/** MediaStore tarama + Aktar teklifleri. Disk/IO yapar. Yalniz YEREL oturumda gonderir (uzak oda: bekler). */
class BackupEngine(private val app: NabizApp) {
    private val s get() = app.backup
    private val resolver: ContentResolver get() = app.contentResolver

    private fun query(selection: String, args: Array<String>, order: String, limit: Int? = null): List<BackupItem> {
        val out = ArrayList<BackupItem>()
        val b = Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
            putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, order)
            if (limit != null) putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
        }
        try {
            resolver.query(
                MediaStore.Files.getContentUri("external"),
                arrayOf(MediaStore.MediaColumns._ID, MediaStore.Files.FileColumns.MEDIA_TYPE, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.DATE_ADDED, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.BUCKET_DISPLAY_NAME),
                b, null,
            )?.use { c ->
                while (c.moveToNext()) out += BackupItem(c.getLong(0), c.getInt(1) == BackupRules.VIDEO, c.getString(2) ?: "", c.getLong(3), c.getLong(4), c.getLong(5), c.getString(6) ?: "")
            }
        } catch (_: Exception) { }
        return out
    }

    private fun count(selection: String, args: Array<String>): Int = try {
        resolver.query(
            MediaStore.Files.getContentUri("external"), arrayOf(MediaStore.MediaColumns._ID),
            Bundle().apply {
                putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
                putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            }, null,
        )?.use { it.count } ?: 0
    } catch (_: Exception) { 0 }

    /** Aktif secime gore en yeni oge (ilk acilista "Bugunden itibaren" imleci). */
    fun newestCursor(): BackupCursor? =
        BackupRules.totalSelection(true, s.albumFilter()).let { (sel, a) -> query(sel, a, "date_added DESC, _id DESC", 1) }.firstOrNull()?.let { BackupCursor(it.dateAdded, it.id) }

    /** Bekleyen / toplam sayilari (idle durum). Izin yoksa dokunmaz. */
    fun refreshCounts() {
        if (!MediaRepo.granted(app)) return
        val v = s.videos.value
        val (sel, args) = BackupRules.selection(s.cursor, v, s.albumFilter())
        val (tsel, targs) = BackupRules.totalSelection(v, s.albumFilter())
        s.setStatus(count(sel, args), count(tsel, targs), running = s.status.value.calisiyor)
        s.refreshSkipped()
    }

    /** Cihazdaki albumler (BUCKET_DISPLAY_NAME), alfabetik. Disk/IO yapar. */
    fun albums(): List<String> {
        val out = sortedSetOf<String>()
        try {
            resolver.query(
                MediaStore.Files.getContentUri("external"), arrayOf(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME),
                Bundle().apply {
                    putString(ContentResolver.QUERY_ARG_SQL_SELECTION, BackupRules.totalSelection(true).first)
                }, null,
            )?.use { c -> while (c.moveToNext()) c.getString(0)?.takeIf { it.isNotBlank() }?.let { out += it } }
        } catch (_: Exception) { }
        return out.toList()
    }

    /** Ilk acilis: secime gore imleci kurar, ac ve zamanla. */
    fun enable(all: Boolean) {
        s.cursor = BackupRules.initialCursor(all, newestCursor())
        s.setEnabled(true)
        refreshCounts()
        BackupScheduler.apply(app, s)
    }

    fun disable() {
        s.setEnabled(false)
        s.setRunning(false)
        BackupScheduler.apply(app, s)
    }

    private fun publish() = app.phone.sendYedekDurum()

    suspend fun runOnce(stopped: () -> Boolean) {
        if (!s.enabled.value || !MediaRepo.granted(app)) return
        // Ayni anda tek tur (WorkManager + "Simdi yedekle").
        if (!RUNNING.compareAndSet(false, true)) return
        try { run(stopped) } finally { RUNNING.set(false); s.setProgress(null) }
    }

    /** Parti gonderimi; basarisizsa >1 ogeli parti tek tek denenir ki bozuk bir dosya digerlerini tutmasin. */
    private suspend fun sendBatch(batch: List<BackupItem>, stopped: () -> Boolean): Boolean {
        val files = ArrayList<AktarFile>()
        val map = HashMap<Int, Uri>()
        val uris = batch.map { MediaRepo.uriFor(it.id, it.video) }
        // Orijinal (EXIF + konum): setRequireOriginal; aciklanamayan ogeler atlanir ama imlec ilerler (donguye girmesin).
        for (u in AktarOriginal.resolve(app, uris).uris) {
            val f = AktarFiles.describe(app, u, files.size) ?: continue
            map[f.fid] = u; files += f
        }
        return files.isEmpty() || app.client.birincil?.let { app.aktar.offerPrepared(it, files, map, "yedek") } == true
    }

    private fun linkAlive() = app.client.birincil?.let(app.client::aktarLink)?.let { it.relayWs == null } == true

    private suspend fun run(stopped: () -> Boolean) {
        refreshCounts()
        // Yalniz yerel oturum: uzak oda (relay) uzerinden yedek yok.
        if (!linkAlive()) { publish(); return }
        val v = s.videos.value
        val ledger = s.ledger
        var cursor = s.cursor
        val (sel, args) = BackupRules.selection(cursor, v, s.albumFilter())
        val all = query(sel, args, "date_added ASC, _id ASC")
        val items = BackupRules.pending(all, ledger)
        if (items.isEmpty()) {
            // Hepsi zaten gonderilmis/atlanmis: imleci ilerlet.
            cursor = BackupRules.advance(cursor, all); s.cursor = cursor
            refreshCounts(); publish(); return
        }
        var done = 0
        val total = s.status.value.toplam
        s.setProgress(0 to items.size)
        s.setStatus(items.size, total, running = true); publish()
        var aborted = false   // baglanti koptu / durduruldu: deneme sayilmaz
        var hadFailure = false // en az bir oge gercekten gonderilemedi
        outer@ for (batch in BackupRules.batches(items)) {
            if (stopped() || !linkAlive()) { aborted = true; break }
            if (sendBatch(batch, stopped)) {
                BackupRules.record(ledger, batch, true)
                done += batch.size
            } else {
                if (!linkAlive() || stopped()) { aborted = true; break }
                // Tek tek dene: sayac yalniz gercekten basarisiz ogeye islesin (tek ogeli parti zaten denendi).
                for (one in batch) {
                    if (stopped() || !linkAlive()) { aborted = true; break@outer }
                    val ok = batch.size > 1 && sendBatch(listOf(one), stopped)
                    if (!ok && !linkAlive()) { aborted = true; break@outer }
                    BackupRules.record(ledger, listOf(one), ok)
                    if (ok) done++ else hadFailure = true
                    s.setProgress(done to items.size)
                }
            }
            s.setProgress(done to items.size)
            s.setStatus((items.size - done).coerceAtLeast(0), total, System.currentTimeMillis() / 1000, running = true); publish()
        }
        // Imlec yalniz tur hatasiz bittiyse ilerler (basarisiz oge sonraki turda yeniden denenir; 3'te atlanir).
        if (!aborted && !hadFailure) { cursor = BackupRules.advance(cursor, all); s.cursor = cursor }
        s.setRunning(false)
        refreshCounts()
        publish()
    }

    companion object { private val RUNNING = java.util.concurrent.atomic.AtomicBoolean(false) }
}
