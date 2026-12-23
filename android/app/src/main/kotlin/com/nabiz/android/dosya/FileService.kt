package com.nabiz.android.dosya

import com.nabiz.android.dil.t
import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.util.Base64
import android.util.Size
import android.webkit.MimeTypeMap
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.DosyaIste
import com.nabiz.android.peer.DosyaKucuk
import com.nabiz.android.peer.DosyaListe
import com.nabiz.android.peer.DosyaSayfa
import com.nabiz.android.peer.PeerMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.io.File

/** Mac ile paylas > Dosyalar (bolum 19.1): liste, kucuk resim, `dosya.iste` -> Aktar teklifi (oto "istek"). Izin denetimi cagiranin isidir. */
class FileService(context: Context, private val aktar: () -> AktarManager?) {
    private val app = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val root: File get() = Environment.getExternalStorageDirectory()

    private fun mimeOf(name: String): String? {
        val ext = name.substringAfterLast('.', "").lowercase().ifEmpty { return null }
        return try { MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) } catch (_: Exception) { null }
    }

    fun list(m: DosyaListe): List<PeerMessage> {
        val dir = FileBrowse.resolve(root, m.yol) ?: return listOf(PeerMessage.Err("yol_gecersiz", "yol", m.id))
        if (!dir.isDirectory) return listOf(PeerMessage.Err("yol_gecersiz", "yol", m.id))
        val p = FileBrowse.page(dir, m.yol, m.ofset, m.adet, ::mimeOf)
        return listOf(DosyaSayfa(m.yol, p.ofset, p.toplam, p.son, p.ogeler, m.id))
    }

    fun request(es: com.nabiz.android.peer.EsId, m: DosyaIste): List<PeerMessage> {
        val mgr = aktar() ?: return listOf(PeerMessage.Err("hata", t("Aktar hazır değil"), m.id))
        val ex = FileBrowse.expand(root, m.yollar)
        if (ex.files.isEmpty()) return listOf(PeerMessage.Err("yol_gecersiz", "yollar", m.id))
        val files = ex.files.mapIndexed { i, f ->
            AktarFile(i, f.name, f.length(), mimeOf(f.name) ?: "application/octet-stream", f.lastModified() / 1000)
        }
        val uris = ex.files.mapIndexed { i, f -> i to Uri.fromFile(f) }.toMap()
        scope.launch { mgr.offerPrepared(es, files, uris, "istek") }
        return emptyList()
    }

    fun thumb(m: DosyaKucuk): List<PeerMessage> {
        val f = FileBrowse.resolve(root, m.yol)?.takeIf { it.isFile } ?: return listOf(PeerMessage.Err("yol_gecersiz", "yol", m.id))
        val mime = mimeOf(f.name).orEmpty()
        val jpeg = if (mime.startsWith("image/") || mime.startsWith("video/")) makeThumb(f, mime.startsWith("video/")) else null
        return listOf(DosyaKucuk(m.yol, jpeg, m.id))
    }

    private fun makeThumb(f: File, video: Boolean): String? {
        for (px in intArrayOf(160, 96)) {
            val bmp = try { decode(f, video, px) } catch (_: Throwable) { null } ?: continue
            val bytes = ThumbFit.fit { q -> ByteArrayOutputStream().also { bmp.compress(Bitmap.CompressFormat.JPEG, q, it) }.toByteArray() }
            bmp.recycle()
            if (bytes != null) return Base64.encodeToString(bytes, Base64.NO_WRAP)
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun decode(f: File, video: Boolean, px: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= 29) {
            val size = Size(px, px)
            return if (video) ThumbnailUtils.createVideoThumbnail(f, size, null) else ThumbnailUtils.createImageThumbnail(f, size, null)
        }
        if (video) {
            val b = ThumbnailUtils.createVideoThumbnail(f.path, android.provider.MediaStore.Images.Thumbnails.MINI_KIND) ?: return null
            return ThumbnailUtils.extractThumbnail(b, px, px)
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, bounds)
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= px && bounds.outHeight / (sample * 2) >= px) sample *= 2
        val b = BitmapFactory.decodeFile(f.path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        return ThumbnailUtils.extractThumbnail(b, px, px)
    }

    companion object {
        /** Android 11+: "Tum dosyalara erisim"; daha eskide READ_EXTERNAL_STORAGE. */
        fun granted(ctx: Context): Boolean =
            if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
            else ctx.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

        /** Sistem ayari: bu uygulama icin "Tum dosyalara erisim" (Android 11+). */
        fun accessIntent(ctx: Context): Intent =
            if (Build.VERSION.SDK_INT >= 30) Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}"))
            else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}"))
    }
}
