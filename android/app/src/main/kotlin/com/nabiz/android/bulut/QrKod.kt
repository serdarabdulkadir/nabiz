package com.nabiz.android.bulut

import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel

/** QR matrisi (ZXing core; Android'e bagimli degil). `true` = koyu modul. Sessiz bolge arayuzde cizilir. */
class QrMatris(val boyut: Int, private val hucre: BooleanArray) {
    operator fun get(x: Int, y: Int): Boolean = hucre[y * boyut + x]
}

object QrKod {
    fun uret(metin: String): QrMatris {
        val m = QRCodeWriter().encode(
            metin, BarcodeFormat.QR_CODE, 0, 0,
            mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0),
        )
        val n = m.width
        return QrMatris(n, BooleanArray(n * n) { m[it % n, it / n] })
    }
}
