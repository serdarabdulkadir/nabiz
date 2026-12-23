package com.nabiz.android.sms

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.Telephony
import android.telephony.SmsManager
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.SmsGelen
import com.nabiz.android.peer.SmsGonder
import com.nabiz.android.peer.SmsKonusma
import com.nabiz.android.peer.SmsKonusmaSayfa
import com.nabiz.android.peer.SmsKonusmalar
import com.nabiz.android.peer.SmsMesaj
import com.nabiz.android.peer.SmsMesajSayfa
import com.nabiz.android.peer.SmsMesajlar
import com.nabiz.android.peer.SmsSonuc
import com.nabiz.android.phone.normalizeDialNumber
import java.util.concurrent.atomic.AtomicInteger

/**
 * Mac ile paylas > SMS (bolum 19.3): sayfali konusma/mesaj okuma, gelen SMS iletme, gonderim.
 * Varsayilan SMS uygulamasi OLMADAN calisir; izin ve anahtar denetimi cagiranin isidir (PhoneFeatures).
 * `showNames`: kisi adi yalniz `kisiler` anahtari acik ve READ_CONTACTS verilmisse aranir.
 */
class SmsService(context: Context, private val showNames: (EsId) -> Boolean, private val send: (EsId, PeerMessage) -> Unit) {
    private val app = context.applicationContext
    private val reqCodes = AtomicInteger(1)

    private fun has(p: String) = app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun name(es: EsId, number: String): String? {
        if (!showNames(es) || !has(Manifest.permission.READ_CONTACTS)) return null
        return try {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
            app.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        } catch (_: Exception) { null }
    }

    private fun canonicalAddresses(): Map<String, String> {
        val out = HashMap<String, String>()
        try {
            app.contentResolver.query(Uri.parse("content://mms-sms/canonical-addresses"), arrayOf("_id", "address"), null, null, null)?.use { c ->
                while (c.moveToNext()) out[c.getString(0)] = c.getString(1) ?: ""
            }
        } catch (_: Exception) { }
        return out
    }

    private fun unread(threadId: Long): Int = try {
        app.contentResolver.query(
            Telephony.Sms.CONTENT_URI, arrayOf("_id"), "thread_id=? AND read=0 AND type=${SmsRules.TYPE_INBOX}", arrayOf(threadId.toString()), null,
        )?.use { it.count } ?: 0
    } catch (_: Exception) { 0 }

    fun conversations(es: EsId, m: SmsKonusmalar): List<PeerMessage> {
        val off = (m.ofset ?: 0).coerceAtLeast(0)
        val n = SmsRules.clampPage(m.adet)
        val items = ArrayList<SmsKonusma>()
        var total = 0
        try {
            val uri = Telephony.Threads.CONTENT_URI.buildUpon().appendQueryParameter("simple", "true").build()
            app.contentResolver.query(uri, arrayOf("_id", "date", "snippet", "recipient_ids"), null, null, "date DESC")?.use { c ->
                total = c.count
                val addr = canonicalAddresses()
                if (c.moveToPosition(off)) {
                    do {
                        val tid = c.getLong(0)
                        val first = (c.getString(3) ?: "").trim().split(' ').firstOrNull().orEmpty()
                        val number = addr[first].orEmpty()
                        items += SmsKonusma(
                            tid.toString(), number, name(es, number), SmsRules.snippet(c.getString(2) ?: ""),
                            c.getLong(1) / 1000, unread(tid),
                        )
                    } while (items.size < n && c.moveToNext())
                }
            }
        } catch (_: Exception) { }
        return listOf(SmsKonusmaSayfa(off, total, off + items.size >= total, items, m.id))
    }

    private fun readMessages(c: Cursor, limit: Int): List<SmsMesaj> {
        val out = ArrayList<SmsMesaj>()
        while (out.size < limit && c.moveToNext()) {
            val type = c.getInt(1)
            out += SmsMesaj(c.getLong(0).toString(), type == SmsRules.TYPE_INBOX, c.getString(2) ?: "", c.getLong(3) / 1000, SmsRules.durum(type))
        }
        return out
    }

    fun messages(es: EsId, m: SmsMesajlar): List<PeerMessage> {
        val kid = SmsRules.parseKid(m.kid) ?: return listOf(PeerMessage.Err("gecersiz_istek", "kid", m.id))
        val n = SmsRules.clampPage(m.adet)
        val sel = StringBuilder()
        val args = ArrayList<String>()
        when (kid) {
            is SmsRules.Kid.Thread -> { sel.append("thread_id=?"); args += kid.id.toString() }
            is SmsRules.Kid.Address -> {
                val digits = kid.numara.filter { it.isDigit() }.takeLast(9)
                sel.append("address LIKE ?"); args += "%$digits"
            }
        }
        m.once?.let { sel.append(" AND date<?"); args += (it * 1000).toString() }
        var list = emptyList<SmsMesaj>()
        try {
            app.contentResolver.query(Telephony.Sms.CONTENT_URI, arrayOf("_id", "type", "body", "date"), sel.toString(), args.toTypedArray(), "date DESC")
                ?.use { list = readMessages(it, n + 1) }
        } catch (_: Exception) { }
        val son = list.size <= n
        return listOf(SmsMesajSayfa(m.kid, list.take(n), son, m.id))
    }

    /** Gelen SMS `es`e iletilir (cagiran izin/anahtar denetler). `tsMs`: alinma zamani. */
    fun onReceived(es: EsId, number: String, text: String, tsMs: Long) {
        val kid = threadFor(number)
        send(es, SmsGelen(kid, number, name(es, number), SmsMesaj("r$tsMs", true, text, tsMs / 1000)))
    }

    private fun threadFor(number: String): String {
        try {
            app.contentResolver.query(Telephony.Sms.CONTENT_URI, arrayOf("thread_id"), "address=?", arrayOf(number), "date DESC")?.use {
                if (it.moveToFirst()) return it.getLong(0).toString()
            }
        } catch (_: Exception) { }
        try {
            val id = Telephony.Threads.getOrCreateThreadId(app, number)
            if (id > 0) return id.toString()
        } catch (_: Exception) { }
        return "a:$number"
    }

    private fun manager(): SmsManager =
        if (Build.VERSION.SDK_INT >= 31) app.getSystemService(SmsManager::class.java) else @Suppress("DEPRECATION") SmsManager.getDefault()

    /** Gonderimi baslatir; sonuc `sms.sonuc` olarak (PendingIntent -> SmsSentReceiver) gelir. Yalniz dogrulama hatasi hemen doner. */
    fun send(es: EsId, m: SmsGonder): List<PeerMessage> {
        SmsRules.validate(m.numara, m.metin)?.let { return listOf(PeerMessage.Err("gecersiz_istek", it, m.id)) }
        val number = normalizeDialNumber(m.numara)!!
        val sm = manager()
        return try {
            val parts = sm.divideMessage(m.metin)
            sahipler[m.istekId] = es
            tracker.register(m.istekId, m.id, number, m.metin, parts.size)
            val sent = ArrayList<PendingIntent>()
            for (i in parts.indices) {
                val i2 = Intent(app, SmsSentReceiver::class.java).setAction(SmsSentReceiver.ACTION).putExtra("istekId", m.istekId)
                // Her parca ayri PendingIntent (extras esitligi etkilemez): benzersiz istek kodu.
                sent += PendingIntent.getBroadcast(app, reqCodes.getAndIncrement(), i2, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            }
            if (parts.size == 1) sm.sendTextMessage(number, null, m.metin, sent[0], null)
            else sm.sendMultipartTextMessage(number, null, parts, ArrayList(sent), null)
            emptyList()
        } catch (_: Exception) {
            tracker.onPart(m.istekId, false); sahipler.remove(m.istekId)
            listOf(SmsSonuc(m.istekId, "basarisiz", null, m.id))
        }
    }

    /** SmsSentReceiver parca sonucunu verir. */
    fun onSentPart(istekId: String, resultCode: Int) {
        val o = tracker.onPart(istekId, resultCode == Activity.RESULT_OK) ?: return
        val mid = if (o.ok) writeSent(o.numara, o.metin) else null
        val es = sahipler.remove(o.istekId) ?: return
        send(es, SmsSonuc(o.istekId, if (o.ok) "gonderildi" else "basarisiz", mid, o.reqId))
    }

    /** Varsayilan SMS uygulamasi degilsek yazma reddedilir: sessizce yok sayilir (Mac yalniz bellekte gosterir). */
    private fun writeSent(number: String, text: String): String? = try {
        val v = ContentValues().apply {
            put("address", number); put("body", text); put("date", System.currentTimeMillis()); put("type", SmsRules.TYPE_SENT); put("read", 1)
        }
        app.contentResolver.insert(Telephony.Sms.Sent.CONTENT_URI, v)?.lastPathSegment
    } catch (_: Exception) { null }

    companion object {
        /** Surec geneli: SmsSentReceiver yeni ornekle calisabilir. */
        val tracker = SmsSendTracker()
        /** `istekId` -> gonderimi isteyen es: sonuc yalniz ona gider. */
        private val sahipler = java.util.concurrent.ConcurrentHashMap<String, EsId>()

        fun granted(ctx: Context): Boolean = listOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.RECEIVE_SMS)
            .all { ctx.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
    }
}
