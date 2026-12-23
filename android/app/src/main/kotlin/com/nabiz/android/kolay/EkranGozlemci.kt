package com.nabiz.android.kolay

import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Ekran goruntusu (bolum 18.3): MediaStore'da `Screenshots` klasorune dusen yeni gorsel `gonder` ile yollanir.
 * Baslangictaki en buyuk _ID'den buyukler yeni sayilir; her gorsel bir kez. Depolama/Fotograf izni yoksa sorgu bos doner.
 */
class EkranGozlemci(private val ctx: Context, private val scope: CoroutineScope, private val gonder: (Uri) -> Unit) {
    private val cr: ContentResolver = ctx.contentResolver
    private val gorulen = HashSet<Long>()
    private var esik = 0L
    private var job: Job? = null
    private val obs = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) { tara() }
    }
    private var kayitli = false

    fun ac() {
        if (kayitli) return
        kayitli = true
        esik = enBuyukId()
        cr.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, obs)
    }

    fun kapat() {
        if (!kayitli) return
        kayitli = false
        cr.unregisterContentObserver(obs)
        job?.cancel()
    }

    private fun enBuyukId(): Long = try {
        cr.query(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Images.Media._ID), null, null, MediaStore.Images.Media._ID + " DESC")
            ?.use { if (it.moveToFirst()) it.getLong(0) else 0L } ?: 0L
    } catch (_: Exception) { 0L }

    private fun tara() {
        job?.cancel()
        job = scope.launch(Dispatchers.IO) {
            delay(400)
            val yeni = try { yeniler() } catch (_: Exception) { emptyList() }
            for (id in yeni) {
                if (gorulen.add(id)) gonder(ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id))
            }
        }
    }

    private fun yeniler(): List<Long> {
        val cols = buildList {
            add(MediaStore.Images.Media._ID)
            if (Build.VERSION.SDK_INT >= 29) { add(MediaStore.Images.Media.RELATIVE_PATH); add(MediaStore.Images.Media.IS_PENDING) }
            else @Suppress("DEPRECATION") add(MediaStore.Images.Media.DATA)
        }.toTypedArray()
        val out = ArrayList<Long>()
        var bekleyen = false
        cr.query(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cols, MediaStore.Images.Media._ID + " > ?", arrayOf(esik.toString()), MediaStore.Images.Media._ID + " ASC")?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                if (Build.VERSION.SDK_INT >= 29) {
                    if (c.getInt(2) == 1) { bekleyen = true; continue }          // yazim suruyor; bitince yeniden bildirilir
                    if (EkranYolu.ekranGoruntusu(c.getString(1))) out += id else if (!bekleyen) esik = maxOf(esik, id)
                } else {
                    if (EkranYolu.ekranGoruntusu(null, c.getString(1))) out += id else if (!bekleyen) esik = maxOf(esik, id)
                }
            }
        }
        return out
    }
}
