package com.nabiz.android.aktar

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Ayarlar: "Aktar'i ac" (varsayilan ACIK), "Mac'ten otomatik kabul" (varsayilan ACIK, yeni anahtar adi: eski kayitli KAPALI deger ezmesin),
 * "Tanimadigim cihazlardan da sormadan al" (LocalSend, varsayilan KAPALI), "Gelen istekleri baloncukta goster" (varsayilan ACIK).
 */
class AktarSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_aktar", Context.MODE_PRIVATE)

    private val _enabled = MutableStateFlow(prefs.getBoolean(KEY_ENABLED, true))
    val enabled: StateFlow<Boolean> = _enabled.asStateFlow()

    private val _autoAccept = MutableStateFlow(prefs.getBoolean(KEY_AUTO, true))
    val autoAccept: StateFlow<Boolean> = _autoAccept.asStateFlow()

    private val _localSend = MutableStateFlow(prefs.getBoolean(KEY_LS, true))
    /** "LocalSend cihazlariyla paylas" (varsayilan ACIK): kapaliyken UDP/HTTP kapali. */
    val localSend: StateFlow<Boolean> = _localSend.asStateFlow()

    fun setLocalSend(on: Boolean) {
        prefs.edit().putBoolean(KEY_LS, on).apply()
        _localSend.value = on
    }

    private val _lsStrict = MutableStateFlow(prefs.getBoolean(KEY_LS_STRICT, true))
    /** "Yalniz sifreli baglanti kabul et" (varsayilan ACIK, v2 anahtar: eski KAPALI kayit ezmesin): acikken duz HTTP LocalSend istekleri 403. */
    val lsStrict: StateFlow<Boolean> = _lsStrict.asStateFlow()

    fun setLsStrict(on: Boolean) {
        prefs.edit().putBoolean(KEY_LS_STRICT, on).apply()
        _lsStrict.value = on
    }

    /** Yedek LocalSend parmak izi (yalniz sertifika hazirlanamayip http'ye dusulunce): kalici rastgele 32 hex. */
    val lsFingerprint: String by lazy {
        prefs.getString(KEY_LS_FP, null)?.takeIf { it.length == 32 } ?: run {
            val b = ByteArray(16).also { java.security.SecureRandom().nextBytes(it) }
            b.joinToString("") { "%02x".format(it.toInt() and 0xFF) }.also { prefs.edit().putString(KEY_LS_FP, it).apply() }
        }
    }

    fun setEnabled(on: Boolean) {
        prefs.edit().putBoolean(KEY_ENABLED, on).apply()
        _enabled.value = on
    }

    fun setAutoAccept(on: Boolean) {
        prefs.edit().putBoolean(KEY_AUTO, on).apply()
        _autoAccept.value = on
    }

    private val _lsAutoStrangers = MutableStateFlow(prefs.getBoolean(KEY_LS_AUTO, false))
    /** "Tanimadigim cihazlardan da sormadan al" (varsayilan KAPALI): acikken yabanci LocalSend teklifleri de onaysiz kabul edilir. */
    val lsAutoStrangers: StateFlow<Boolean> = _lsAutoStrangers.asStateFlow()

    fun setLsAutoStrangers(on: Boolean) {
        prefs.edit().putBoolean(KEY_LS_AUTO, on).apply()
        _lsAutoStrangers.value = on
    }

    private val _baloncuk = MutableStateFlow(com.nabiz.android.Surum.baloncukVar && prefs.getBoolean(KEY_BALONCUK, true))
    /** "Gelen istekleri baloncukta goster" (varsayilan ACIK): ekran ustunde cam kart; izin yoksa heads-up bildirim yedek. */
    val baloncuk: StateFlow<Boolean> = _baloncuk.asStateFlow()

    fun setBaloncuk(on: Boolean) {
        if (!com.nabiz.android.Surum.baloncukVar) return   // Play surumunde overlay izni yok
        prefs.edit().putBoolean(KEY_BALONCUK, on).apply()
        _baloncuk.value = on
    }

    private companion object {
        const val KEY_ENABLED = "aktar_acik"
        /** v2: varsayilan ACIK'a donunce eski ("otomatik_kabul", varsayilan KAPALI) kayit yok sayilir. */
        const val KEY_AUTO = "otomatik_kabul_mac_v2"
        const val KEY_LS_AUTO = "localsend_yabanci_oto"
        const val KEY_BALONCUK = "baloncuk_goster"
        const val KEY_LS = "localsend_acik"
        const val KEY_LS_FP = "localsend_parmak_izi"
        /** v2: varsayilan ACIK; eski ("localsend_yalniz_sifreli", varsayilan KAPALI) kayit yok sayilir. */
        const val KEY_LS_STRICT = "localsend_yalniz_sifreli_v2"
    }
}
