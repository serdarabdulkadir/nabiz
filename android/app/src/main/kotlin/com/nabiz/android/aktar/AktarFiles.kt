package com.nabiz.android.aktar

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import com.nabiz.android.peer.AktarFile

/** Gonderilecek uri'lerin ad / boyut / tur / degisme bilgisi (ContentResolver). Disk/IO yapar: ana iplikte cagirma. */
object AktarFiles {
    private data class Meta(val name: String?, val size: Long?, val modifiedSec: Long?)

    private fun query(r: ContentResolver, u: Uri): Meta {
        var name: String? = null
        var size: Long? = null
        var mod: Long? = null
        try {
            r.query(u, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { name = c.getString(it) }
                    c.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 }?.let { if (!c.isNull(it)) size = c.getLong(it) }
                    // SAF belgeleri: last_modified (ms); MediaStore: date_modified (sn).
                    c.getColumnIndex("last_modified").takeIf { it >= 0 }?.let { if (!c.isNull(it)) mod = c.getLong(it) / 1000 }
                    // Galeri / MediaStore: once cekim tarihi (datetaken, ms), sonra date_modified (sn; bazi saglayicilar ms verir).
                    if (mod == null) {
                        val taken = c.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN).takeIf { it >= 0 && !c.isNull(it) }?.let { c.getLong(it) }
                        val modified = c.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED).takeIf { it >= 0 && !c.isNull(it) }?.let { c.getLong(it) }
                        mod = AktarTime.pick(taken, modified)
                    }
                }
            }
        } catch (_: Exception) { }
        return Meta(name, size, mod?.let { AktarTime.toEpochSec(it) })
    }

    /** Gorunen ad (MediaStore DISPLAY_NAME / OpenableColumns); okunamazsa null. */
    fun displayName(ctx: Context, u: Uri): String? = query(ctx.contentResolver, u).name

    /** Boyutu bulunamayan dosya null (gonderilemez). */
    fun describe(ctx: Context, u: Uri, fid: Int): AktarFile? {
        val r = ctx.contentResolver
        val m = query(r, u)
        var size: Long? = m.size?.takeIf { it >= 0 }
        if (size == null) {
            size = try { r.openAssetFileDescriptor(u, "r")?.use { it.length }?.takeIf { it >= 0 } } catch (_: Exception) { null }
        }
        val finalSize: Long = size ?: return null
        val name = m.name?.takeIf { it.isNotBlank() } ?: u.lastPathSegment ?: "dosya"
        val tur: String = (try { r.getType(u) } catch (_: Exception) { null }) ?: "application/octet-stream"
        return AktarFile(fid, name, finalSize, tur, m.modifiedSec?.takeIf { it > 0 })
    }

    /** Paylas sayfasinda gosterilen toplam boyut (bilinmeyenler atlanir). */
    fun totalSize(ctx: Context, uris: List<Uri>): Long = uris.sumOf { u ->
        val r = ctx.contentResolver
        query(r, u).size?.takeIf { it >= 0 } ?: 0L
    }
}

/** Zaman damgasi saniyeye: 1e11'den buyukse milisaniyedir (ornegin HyperOS Galeri date_modified). */
object AktarTime {
    fun toEpochSec(v: Long): Long = if (v > 100_000_000_000L) v / 1000 else v

    /** Cekim tarihi (DATE_TAKEN, ms) varsa o, yoksa date_modified; 0 / negatif "yok" sayilir. Sonuc saniye. */
    fun pick(takenMs: Long?, modified: Long?): Long? =
        (takenMs?.takeIf { it > 0 } ?: modified?.takeIf { it > 0 })?.let { toEpochSec(it) }
}
