package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.app.Activity
import android.os.Bundle
import android.widget.Toast
import com.nabiz.android.NabizApp

/**
 * Yari saydam, gorunmez etkinlik (bolum 18.1): Android arka planda panoyu okutmaz; pencere odagi gelince panoyu okur,
 * Mac'e gonderir ve kapanir. Hizli Ayarlar kutucugu ve kalici bildirim eylemi acar.
 */
class PanoActivity : Activity() {
    private var bitti = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        com.nabiz.android.service.NabizService.start(this)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || bitti) return
        bitti = true
        val s = (application as NabizApp).kolay.panoGonder()
        val metin = when (s) {
            KolayManager.PanoSonuc.GONDERILDI -> t("Pano Mac'e gönderildi")
            KolayManager.PanoSonuc.KAPALI -> t("Ortak pano kapalı")
            KolayManager.PanoSonuc.HASSAS -> t("Hassas pano gönderilmedi")
            KolayManager.PanoSonuc.BOS -> t("Pano boş")
            KolayManager.PanoSonuc.BUYUK -> t("Pano çok büyük")
            KolayManager.PanoSonuc.AYNI -> t("Pano zaten gönderildi")
            KolayManager.PanoSonuc.BAGLI_DEGIL -> t("Mac bağlı değil")
        }
        Toast.makeText(applicationContext, metin, Toast.LENGTH_SHORT).show()
        finish()
        overridePendingTransition(0, 0)
    }
}
