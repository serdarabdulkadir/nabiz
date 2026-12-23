package com.nabiz.android.sms

import com.nabiz.android.phone.normalizeDialNumber

/** SMS saf kurallari (bolum 19.3), JVM testli. */
object SmsRules {
    const val MAX_TEXT = 1600
    const val SNIPPET = 200
    const val DEFAULT_PAGE = 50
    const val MAX_PAGE = 200

    // Telephony.Sms.MESSAGE_TYPE_*
    const val TYPE_INBOX = 1
    const val TYPE_SENT = 2
    const val TYPE_OUTBOX = 4
    const val TYPE_FAILED = 5
    const val TYPE_QUEUED = 6

    fun clampPage(adet: Int?): Int = (adet ?: DEFAULT_PAGE).coerceIn(1, MAX_PAGE)

    /** Gecersiz alan adi ("numara" / "metin") ya da null (gecerli). Metin bos olamaz, en cok [MAX_TEXT] karakter. */
    fun validate(numara: String, metin: String): String? = when {
        normalizeDialNumber(numara) == null -> "numara"
        metin.isBlank() || metin.length > MAX_TEXT -> "metin"
        else -> null
    }

    /** Konusma onizlemesi: en cok [SNIPPET] karakter (vekil cift ortasindan kesilmez). */
    fun snippet(s: String): String {
        if (s.length <= SNIPPET) return s
        val cut = if (Character.isHighSurrogate(s[SNIPPET - 1])) SNIPPET - 1 else SNIPPET
        return s.substring(0, cut)
    }

    /** Giden mesaj durumu (Telephony type); gelen icin null. */
    fun durum(type: Int): String? = when (type) {
        TYPE_SENT -> "gonderildi"
        TYPE_FAILED -> "basarisiz"
        TYPE_OUTBOX, TYPE_QUEUED -> "bekliyor"
        else -> null
    }

    sealed class Kid {
        data class Thread(val id: Long) : Kid()
        /** Henuz thread'i olmayan yeni gelen mesaj: "a:<numara>". */
        data class Address(val numara: String) : Kid()
    }

    fun parseKid(kid: String): Kid? {
        if (kid.startsWith("a:")) return kid.substring(2).takeIf { it.isNotBlank() }?.let { Kid.Address(it) }
        return kid.toLongOrNull()?.takeIf { it >= 0 }?.let { Kid.Thread(it) }
    }

    private const val GSM_BASIC = "@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ ÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà"
    private const val GSM_EXT = "^{}\\[~]|€"

    /** Metin GSM 7-bit mi (Turkce ş, ğ, ı, İ degil: UCS-2'ye duser). */
    fun isGsm7(s: String): Boolean = s.all { it in GSM_BASIC || it in GSM_EXT }

    /** Tahmini SMS parca sayisi: GSM 160 / 153, UCS-2 70 / 67 (cok parcali basliga gore). Gercek gonderimde SmsManager.divideMessage kullanilir. */
    fun partCount(s: String): Int {
        if (s.isEmpty()) return 1
        return if (isGsm7(s)) {
            val n = s.sumOf { (if (it in GSM_EXT) 2 else 1).toInt() }
            if (n <= 160) 1 else (n + 152) / 153
        } else {
            val n = s.length
            if (n <= 70) 1 else (n + 66) / 67
        }
    }
}

/** Cok parcali gonderimin parca sonuclari: ilk hata hemen "basarisiz", hepsi tamam olunca "gonderildi". */
class SmsSendTracker {
    class Pending(val istekId: String, val reqId: Long?, val numara: String, val metin: String, var left: Int, var done: Boolean = false)
    data class Outcome(val istekId: String, val reqId: Long?, val numara: String, val metin: String, val ok: Boolean)

    private val map = HashMap<String, Pending>()

    @Synchronized fun register(istekId: String, reqId: Long?, numara: String, metin: String, parts: Int) {
        map[istekId] = Pending(istekId, reqId, numara, metin, parts.coerceAtLeast(1))
    }

    /** Sonuc kesinlestiyse (ilk hata ya da son parca) dondurur; aksi halde / bilinmeyen istek icin null. */
    @Synchronized fun onPart(istekId: String, ok: Boolean): Outcome? {
        val p = map[istekId] ?: return null
        if (p.done) return null
        if (!ok) { p.done = true; map.remove(istekId); return Outcome(p.istekId, p.reqId, p.numara, p.metin, false) }
        p.left--
        if (p.left > 0) return null
        p.done = true
        map.remove(istekId)
        return Outcome(p.istekId, p.reqId, p.numara, p.metin, true)
    }
}
