package com.nabiz.android.aktar

import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.LruCache
import android.util.Size

/** Nabiz ici secicinin bir ogesi: MediaStore kaydi (orijinal dosya; gonderirken setRequireOriginal uygulanir). */
data class MediaItem(val id: Long, val uri: Uri, val video: Boolean, val name: String, val takenMs: Long)

/** Saf kurallar (JVM testli). */
object MediaRules {
    /** Secici icin gereken calisma zamani izinleri (surume gore). */
    fun permissions(sdk: Int): List<String> = when {
        sdk >= 33 -> listOf("android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO") + loc(sdk)
        else -> listOf("android.permission.READ_EXTERNAL_STORAGE") + loc(sdk)
    }

    private fun loc(sdk: Int) = if (sdk >= 29) listOf("android.permission.ACCESS_MEDIA_LOCATION") else emptyList()

    /** Siralama anahtari: cekim tarihi yoksa eklenme tarihi (sn -> ms). */
    fun sortKeyMs(takenMs: Long, addedSec: Long): Long = if (takenMs > 0) takenMs else addedSec * 1000
}

/** MediaStore sorgusu (sayfali, yeniden eskiye) ve kucuk resimler. Disk/IO yapar: ana iplikte cagirma. */
object MediaRepo {
    const val PAGE = 90

    fun granted(ctx: Context): Boolean =
        MediaRules.permissions(Build.VERSION.SDK_INT).filter { !it.endsWith("ACCESS_MEDIA_LOCATION") }
            .all { ctx.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    fun page(ctx: Context, offset: Int, limit: Int = PAGE): List<MediaItem> {
        val out = ArrayList<MediaItem>()
        val args = Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, "${MediaStore.Files.FileColumns.MEDIA_TYPE} IN (?, ?)")
            putStringArray(
                ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS,
                arrayOf(MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(), MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString()),
            )
            putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC")
            putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
            putInt(ContentResolver.QUERY_ARG_OFFSET, offset)
        }
        try {
            ctx.contentResolver.query(
                MediaStore.Files.getContentUri("external"),
                arrayOf(
                    MediaStore.MediaColumns._ID, MediaStore.Files.FileColumns.MEDIA_TYPE, MediaStore.MediaColumns.DISPLAY_NAME,
                    MediaStore.MediaColumns.DATE_TAKEN, MediaStore.MediaColumns.DATE_ADDED,
                ),
                args, null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0)
                    val video = c.getInt(1) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
                    out += MediaItem(id, uriFor(id, video), video, c.getString(2) ?: "", MediaRules.sortKeyMs(c.getLong(3), c.getLong(4)))
                }
            }
        } catch (_: Exception) { }
        return out
    }

    fun uriFor(id: Long, video: Boolean): Uri = ContentUris.withAppendedId(
        if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id,
    )

    private val cache = object : LruCache<String, Bitmap>((Runtime.getRuntime().maxMemory() / 1024 / 8).toInt()) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount / 1024
    }

    @Suppress("DEPRECATION")
    fun thumbnail(ctx: Context, item: MediaItem, px: Int = 256): Bitmap? {
        val key = item.uri.toString()
        cache.get(key)?.let { return it }
        val b = try {
            if (Build.VERSION.SDK_INT >= 29) ctx.contentResolver.loadThumbnail(item.uri, Size(px, px), null)
            else if (item.video) MediaStore.Video.Thumbnails.getThumbnail(ctx.contentResolver, item.id, MediaStore.Video.Thumbnails.MINI_KIND, null)
            else MediaStore.Images.Thumbnails.getThumbnail(ctx.contentResolver, item.id, MediaStore.Images.Thumbnails.MINI_KIND, null)
        } catch (_: Exception) { null }
        if (b != null) cache.put(key, b)
        return b
    }
}
