package com.nabiz.android.kolay

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.FileNotFoundException

/** Gelen pano resmini diske yazmadan (bellekten boru ile) panoya koymak icin (bolum 18.6). */
class PanoProvider : ContentProvider() {
    override fun onCreate() = true

    override fun getType(uri: Uri) = "image/png"

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
        val cols = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(cols).apply { addRow(arrayOf<Any?>("pano.png", veri?.size?.toLong())) }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val b = veri ?: throw FileNotFoundException("pano yok")
        val pipe = ParcelFileDescriptor.createPipe()
        Thread {
            try { ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { it.write(b) } } catch (_: Exception) { }
        }.start()
        return pipe[0]
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0

    companion object {
        val AUTHORITY: String = com.nabiz.android.BuildConfig.APPLICATION_ID + ".pano"
        @Volatile var veri: ByteArray? = null
        val uri: Uri = Uri.parse("content://$AUTHORITY/pano.png")
    }
}
