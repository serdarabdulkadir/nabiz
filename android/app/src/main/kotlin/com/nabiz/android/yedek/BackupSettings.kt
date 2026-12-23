package com.nabiz.android.yedek

import android.content.Context
import com.nabiz.android.peer.YedekDurum
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Ayarlar > Fotograf yedekleme (varsayilan KAPALI; "Yalniz sarjdayken" ve "Videolari da" ACIK) ve imlec/durum, SharedPreferences. */
class BackupSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_yedek", Context.MODE_PRIVATE)

    private val _enabled = MutableStateFlow(com.nabiz.android.Surum.topluYedekVar && prefs.getBoolean("enabled", false))
    val enabled: StateFlow<Boolean> = _enabled.asStateFlow()
    private val _onlyCharging = MutableStateFlow(prefs.getBoolean("onlyCharging", true))
    val onlyCharging: StateFlow<Boolean> = _onlyCharging.asStateFlow()
    private val _videos = MutableStateFlow(prefs.getBoolean("videos", true))
    val videos: StateFlow<Boolean> = _videos.asStateFlow()

    private val appCtx = context.applicationContext
    /** Gonderilmis imzalar ve deneme sayaci (SQLite). */
    val ledger: BackupLedger by lazy { BackupLedger(appCtx) }

    private val _albumsAll = MutableStateFlow(prefs.getBoolean("albumsAll", false))
    /** "Tumu" secili mi (album suzgeci yok). */
    val albumsAll: StateFlow<Boolean> = _albumsAll.asStateFlow()
    private val _albums = MutableStateFlow(prefs.getStringSet("albums", null)?.toSet() ?: BackupRules.DEFAULT_ALBUMS)
    val albums: StateFlow<Set<String>> = _albums.asStateFlow()
    /** Sorgu icin etkin kume: null = Tumu. */
    fun albumFilter(): Set<String>? = if (_albumsAll.value) null else _albums.value

    /** Secim genisleyince (yeni album eklenince) imlec sifirlanir; BackupLedger imzalari tekrar gonderimi onler. */
    fun setAlbumsAll(on: Boolean) {
        val widened = BackupRules.selectionWidened(_albumsAll.value, _albums.value, on, _albums.value)
        prefs.edit().putBoolean("albumsAll", on).apply(); _albumsAll.value = on
        if (widened) cursor = BackupCursor.ZERO
    }
    fun setAlbums(v: Set<String>) {
        val widened = BackupRules.selectionWidened(_albumsAll.value, _albums.value, _albumsAll.value, v)
        prefs.edit().putStringSet("albums", v).apply(); _albums.value = v
        if (widened) cursor = BackupCursor.ZERO
    }

    private val _progress = MutableStateFlow<Pair<Int, Int>?>(null)
    /** Calisan turun (yapilan, toplam) ilerlemesi; bostayken null. */
    val progress: StateFlow<Pair<Int, Int>?> = _progress.asStateFlow()
    fun setProgress(p: Pair<Int, Int>?) { _progress.value = p }

    private val _skipped = MutableStateFlow<List<SkippedItem>>(emptyList())
    /** 3 denemede gonderilemeyip atlananlar. */
    val skipped: StateFlow<List<SkippedItem>> = _skipped.asStateFlow()
    fun refreshSkipped() { _skipped.value = ledger.skipped() }

    private val _status = MutableStateFlow(readStatus())
    /** Mac'e gonderilen ve ana ekranda gosterilen durum. */
    val status: StateFlow<YedekDurum> = _status.asStateFlow()

    private fun readStatus() = YedekDurum(
        prefs.getInt("pending", 0), prefs.getInt("total", 0),
        prefs.getLong("last", 0L).takeIf { it > 0 }, false,
    )

    var cursor: BackupCursor
        get() = BackupCursor(prefs.getLong("curDate", 0), prefs.getLong("curId", 0))
        set(v) { prefs.edit().putLong("curDate", v.dateAdded).putLong("curId", v.id).apply() }

    fun setEnabled(on: Boolean) { if (on && !com.nabiz.android.Surum.topluYedekVar) return; prefs.edit().putBoolean("enabled", on).apply(); _enabled.value = on }
    fun setOnlyCharging(on: Boolean) { prefs.edit().putBoolean("onlyCharging", on).apply(); _onlyCharging.value = on }
    fun setVideos(on: Boolean) { prefs.edit().putBoolean("videos", on).apply(); _videos.value = on }

    fun setStatus(pending: Int, total: Int, lastSec: Long? = _status.value.son, running: Boolean = false) {
        prefs.edit().putInt("pending", pending).putInt("total", total).putLong("last", lastSec ?: 0L).apply()
        _status.value = YedekDurum(pending, total, lastSec, running)
    }

    fun setRunning(running: Boolean) { _status.value = _status.value.copy(calisiyor = running) }
}
