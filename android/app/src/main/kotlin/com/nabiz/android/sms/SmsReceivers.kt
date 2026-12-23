package com.nabiz.android.sms

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony
import com.nabiz.android.NabizApp
import kotlin.concurrent.thread

/** SMS_RECEIVED: gelen mesaj, `sms` anahtari acik ve izinler tamamsa Mac'e `sms.gelen` olarak iletilir. */
class SmsReceivedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val msgs = Telephony.Sms.Intents.getMessagesFromIntent(intent)?.takeIf { it.isNotEmpty() } ?: return
        val app = context.applicationContext as? NabizApp ?: return
        // Ayni gondericinin parcalari birlestirilir.
        val byNumber = LinkedHashMap<String, StringBuilder>()
        var ts = System.currentTimeMillis()
        for (m in msgs) {
            val n = m.originatingAddress ?: continue
            byNumber.getOrPut(n) { StringBuilder() }.append(m.messageBody.orEmpty())
            if (m.timestampMillis > 0) ts = m.timestampMillis
        }
        val pr = goAsync()
        thread(name = "sms-gelen") {
            try { for ((n, b) in byNumber) app.phone.onSmsReceived(n, b.toString(), ts) } catch (_: Exception) { } finally { pr.finish() }
        }
    }
}

/** Gonderim sonucu (PendingIntent): parca basina bir kez. */
class SmsSentReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("istekId") ?: return
        val app = context.applicationContext as? NabizApp ?: return
        val code = resultCode
        val pr = goAsync()
        thread(name = "sms-sonuc") {
            try { app.phone.onSmsSentPart(id, code) } catch (_: Exception) { } finally { pr.finish() }
        }
    }

    companion object { const val ACTION = "com.nabiz.android.SMS_SENT" }
}
