package com.nabiz.android.aktar

import com.nabiz.android.dil.t
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast

/** Biten gelen dosyayi sistem goruntuleyicisiyle acar (MediaStore uri + ACTION_VIEW). Dosya silinmisse sade uyari. */
object AktarOpen {
    fun open(ctx: Context, t: TransferInfo) {
        if (t.dir != TransferDir.IN || t.status != TransferStatus.DONE) return
        val loc = t.locations.firstOrNull()
        if (loc == null || !loc.startsWith("content:")) { toast(ctx, t("Dosya açılamadı")); return }
        val uri = Uri.parse(loc)
        if (!exists(ctx, uri)) { toast(ctx, t("Dosya silinmiş")); return }
        val mime = t.files.firstOrNull()?.tur?.takeIf { it.contains('/') } ?: ctx.contentResolver.getType(uri) ?: "*/*"
        val i = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        try { ctx.startActivity(i) } catch (_: ActivityNotFoundException) { toast(ctx, t("Bu dosyayı açan uygulama yok")) } catch (_: Exception) { toast(ctx, t("Dosya açılamadı")) }
    }

    private fun exists(ctx: Context, uri: Uri): Boolean = try {
        ctx.contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
    } catch (_: Exception) { false }

    private fun toast(ctx: Context, text: String) = Toast.makeText(ctx, text, Toast.LENGTH_SHORT).show()
}
