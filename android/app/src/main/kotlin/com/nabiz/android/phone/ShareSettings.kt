package com.nabiz.android.phone

import android.content.Context
import com.nabiz.android.Surum
import com.nabiz.android.peer.PeerMessage
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** "Mac ile paylas" anahtarlari (docs/protokol.md bolum 10). */
data class ShareFlags(
    val bildirimler: Boolean = false,
    val cagriYonetimi: Boolean = false,
    val kisiler: Boolean = false,
    val aramaGecmisi: Boolean = false,
    /** Bolum 19.1: telefonun dosyalarina goz at. */
    val dosyalar: Boolean = false,
    /** Bolum 19.3: SMS oku / gonder. */
    val sms: Boolean = false,
    /** Bolum 21: Mac telefonu kilitleyebilsin (cihaz yoneticisi gerekir). */
    val kilit: Boolean = false,
    /** Bolum 23.4: Mac "Telefon nerede" sorabilsin (yalniz on planda, tek seferlik). */
    val konum: Boolean = false,
)

/** Es basina daraltma: genel anahtar VE esin izni (yeni este hassas izinler kapali). */
fun ShareFlags.esIcin(izinli: (ShareKey) -> Boolean) = ShareFlags(
    bildirimler && izinli(ShareKey.BILDIRIMLER), cagriYonetimi && izinli(ShareKey.CAGRI), kisiler && izinli(ShareKey.KISILER),
    aramaGecmisi && izinli(ShareKey.ARAMA_GECMISI), dosyalar && izinli(ShareKey.DOSYALAR), sms && izinli(ShareKey.SMS),
    kilit && izinli(ShareKey.KILIT), konum && izinli(ShareKey.KONUM),
)

/** Sistem izinlerinin o anki durumu. `cagri*`: READ_PHONE_STATE + ANSWER_PHONE_CALLS + CALL_PHONE hepsi. */
data class SystemGrants(
    val bildirimErisimi: Boolean = false,
    val cagri: Boolean = false,
    val kisiler: Boolean = false,
    val aramaGecmisi: Boolean = false,
    /** Bildirim dinleyicisi su an bagli mi (erisim verilmis olsa da baglanana kadar bildirim yollanamaz). */
    val bildirimBagli: Boolean = true,
    /** Tum dosyalara erisim (Android 11+; eskide READ_EXTERNAL_STORAGE). */
    val dosyalar: Boolean = false,
    /** READ_SMS + SEND_SMS + RECEIVE_SMS hepsi. */
    val sms: Boolean = false,
    /** Cihaz yoneticisi (force-lock) etkin mi. */
    val kilit: Boolean = false,
    /** Rahatsiz Etme erisimi (sessiz zil modu icin). */
    val rahatsizEtme: Boolean = false,
    /** ACCESS_FINE_LOCATION (arka plan konumu istenmez). */
    val konum: Boolean = false,
)

enum class ShareKey(val wire: String) { BILDIRIMLER("bildirimler"), CAGRI("cagriYonetimi"), KISILER("kisiler"), ARAMA_GECMISI("aramaGecmisi"), DOSYALAR("dosyalar"), SMS("sms"), KILIT("telefonKilidi"), KONUM("konum") }

/** Bolum 19: anahtar acik VE sistem izni verilmisse `dosya.*` / `sms.*` istekleri islenir (perm.state'e eklenmez; kapaliysa `error izin_yok`). */
fun filesEnabled(flags: ShareFlags, grants: SystemGrants) = flags.dosyalar && grants.dosyalar
fun smsEnabled(flags: ShareFlags, grants: SystemGrants) = flags.sms && grants.sms
/** Bolum 23.4: anahtar acik VE hassas konum izni verilmisse `konum.iste` yanitlanir. */
fun konumEnabled(flags: ShareFlags, grants: SystemGrants) = flags.konum && grants.konum

/** Tek kaynak: anahtar acik VE sistem izni verilmisse true. */
fun computePermState(flags: ShareFlags, grants: SystemGrants) = PeerMessage.PermState(
    bildirimler = flags.bildirimler && grants.bildirimErisimi && grants.bildirimBagli,
    cagriYonetimi = flags.cagriYonetimi && grants.cagri,
    kisiler = flags.kisiler && grants.kisiler,
    aramaGecmisi = flags.aramaGecmisi && grants.aramaGecmisi,
)

/** Anahtarlar SharedPreferences'ta, varsayilan hepsi kapali. */
class ShareSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_share", Context.MODE_PRIVATE)
    private val _flags = MutableStateFlow(read())
    val flags: StateFlow<ShareFlags> = _flags.asStateFlow()

    private fun read() = ShareFlags(
        prefs.getBoolean(ShareKey.BILDIRIMLER.wire, false),
        prefs.getBoolean(ShareKey.CAGRI.wire, false),
        prefs.getBoolean(ShareKey.KISILER.wire, false),
        // Play surumunde bu uc ozellik kodda kalir ama anahtar her zaman kapali okunur.
        Surum.aramaGecmisiVar && prefs.getBoolean(ShareKey.ARAMA_GECMISI.wire, false),
        Surum.dosyalarVar && prefs.getBoolean(ShareKey.DOSYALAR.wire, false),
        Surum.smsVar && prefs.getBoolean(ShareKey.SMS.wire, false),
        prefs.getBoolean(ShareKey.KILIT.wire, false),
        prefs.getBoolean(ShareKey.KONUM.wire, false),
    )

    fun set(key: ShareKey, on: Boolean) {
        if (on && ((key == ShareKey.SMS && !Surum.smsVar) || (key == ShareKey.DOSYALAR && !Surum.dosyalarVar) || (key == ShareKey.ARAMA_GECMISI && !Surum.aramaGecmisiVar))) return
        prefs.edit().putBoolean(key.wire, on).apply()
        _flags.value = read()
    }

    companion object {
        /** Genel anahtarlar, es kaydina tasimak icin (PeerStore). */
        fun izinHaritasi(context: Context): Map<String, Boolean> {
            val p = context.applicationContext.getSharedPreferences("nabiz_share", Context.MODE_PRIVATE)
            return ShareKey.entries.associate { it.wire to p.getBoolean(it.wire, false) }
        }
    }
}
