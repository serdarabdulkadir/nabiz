package com.nabiz.android.kolay

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.nabiz.android.NabizApp

/** Telefonu bul bildirimindeki Durdur eylemi ve "Mac'te caliyor" medya dugmeleri. */
class KolayActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val kolay = (context.applicationContext as NabizApp).kolay
        when (intent.action) {
            BulKontrol.ACTION_DUR -> kolay.bul.dur(true)
            MacOturumu.ACTION_TUS -> kolay.macMedyaTusu(intent.getStringExtra(MacOturumu.EK_EYLEM) ?: return)
        }
    }
}
