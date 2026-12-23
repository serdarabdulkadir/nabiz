package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import com.nabiz.android.NabizApp
import com.nabiz.android.service.NabizService

/** Ikinci paylas hedefi "Mac'te aç" (bolum 18.2): metinden URL ayiklanir ve Mac'e gider; URL yoksa metin pano olarak gider. */
class LinkShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        NabizService.start(this)
        val metin = intent?.takeIf { it.action == Intent.ACTION_SEND }?.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
        val ok = metin.isNotEmpty() && (application as NabizApp).let { it.kolay.macteAc(it.client.hedef, metin) }
        Toast.makeText(applicationContext, if (ok) t("Mac'e gönderildi") else t("Gönderilemedi: Mac bağlı değil ya da pano kapalı"), Toast.LENGTH_SHORT).show()
        finish()
        overridePendingTransition(0, 0)
    }
}
