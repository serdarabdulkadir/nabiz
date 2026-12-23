package com.nabiz.android.aktar

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore

/** Uri'nin geldigi saglayici turu: MediaStore (authority `media`) ya da baska (Galeri paylas saglayicisi, FileProvider...). */
enum class UriKind { MEDIA, OTHER }

/** Saf kurallar (JVM testli): android sinifi kullanmaz. */
object OriginalRules {
    fun kind(authority: String?): UriKind = if (authority == "media") UriKind.MEDIA else UriKind.OTHER

    /** "Bilgileri silinmis kopya": gorselin adi yalniz rakam (uzanti haric) ve icerikte EXIF (kamera / cekim tarihi) yok. */
    fun looksStripped(name: String?, hasExif: Boolean): Boolean {
        if (name.isNullOrBlank() || hasExif) return false
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        return base.isNotEmpty() && base.all { it in '0'..'9' }
    }

    private val PATH = Regex("(/storage/[^?#]+|/sdcard/[^?#]+)")

    /**
     * Uri yolunda (cozulmus) gercek dosya yolu varsa onu verir; yoksa null. Yalniz kesin yol: tahmin yok.
     * Uygulama onbellegi / ozel veri yollari (Android/data, Android/obb) orijinal sayilmaz.
     */
    fun realPath(uriPath: String?): String? {
        val m = PATH.find(uriPath ?: return null) ?: return null
        val p = m.value.trimEnd('/')
        if (p.contains("/Android/data/") || p.contains("/Android/obb/") || p.contains("..")) return null
        return p.takeIf { it.substringAfterLast('/').isNotEmpty() }
    }
}

/** Paylasilan uri'leri bayt bayt orijinale cozer (EXIF + konum dahil). Disk/IO yapar: ana iplikte cagirma. */
object AktarOriginal {
    data class Resolved(val uris: List<Uri>, val stripped: Int)

    fun hasMediaLocation(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < 29 ||
            ctx.checkSelfPermission(Manifest.permission.ACCESS_MEDIA_LOCATION) == PackageManager.PERMISSION_GRANTED

    fun resolve(ctx: Context, uris: List<Uri>): Resolved {
        var stripped = 0
        val out = uris.map { u ->
            val type = try { ctx.contentResolver.getType(u) } catch (_: Exception) { null } ?: ""
            when {
                OriginalRules.kind(u.authority) == UriKind.MEDIA -> requireOriginal(ctx, u)
                type.startsWith("image/") -> {
                    val name = AktarFiles.displayName(ctx, u)
                    if (!OriginalRules.looksStripped(name, hasExif(ctx, u))) u
                    else {
                        val found = findByPath(ctx, OriginalRules.realPath(u.path))
                        if (found != null) requireOriginal(ctx, found) else { stripped++; u }
                    }
                }
                else -> u
            }
        }
        return Resolved(out, stripped)
    }

    /** Konum bilgisini kirpmayan surum (Android 10+, ACCESS_MEDIA_LOCATION gerekir). Acilamazsa uri aynen doner. */
    private fun requireOriginal(ctx: Context, u: Uri): Uri {
        if (Build.VERSION.SDK_INT < 29 || !hasMediaLocation(ctx)) return u
        return try {
            val o = MediaStore.setRequireOriginal(u)
            ctx.contentResolver.openAssetFileDescriptor(o, "r")?.use { o } ?: u
        } catch (_: Exception) { u }
    }

    private fun findByPath(ctx: Context, path: String?): Uri? {
        if (path == null) return null
        return try {
            ctx.contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Images.Media._ID),
                "${MediaStore.Images.Media.DATA}=?", arrayOf(path), null,
            )?.use { c -> if (c.count == 1 && c.moveToFirst()) ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, c.getLong(0)) else null }
        } catch (_: Exception) { null }
    }

    private fun hasExif(ctx: Context, u: Uri): Boolean = try {
        ctx.contentResolver.openInputStream(u)?.use { ins ->
            val e = android.media.ExifInterface(ins)
            listOf(
                android.media.ExifInterface.TAG_MAKE, android.media.ExifInterface.TAG_MODEL,
                android.media.ExifInterface.TAG_DATETIME_ORIGINAL,
            ).any { !e.getAttribute(it).isNullOrBlank() }
        } ?: false
    } catch (_: Exception) { false }
}
