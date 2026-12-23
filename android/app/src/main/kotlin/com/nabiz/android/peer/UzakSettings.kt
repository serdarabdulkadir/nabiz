package com.nabiz.android.peer

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Ayarlar > "Uzaktan erisim" (varsayilan ACIK; bolum 17) ve bulut oda site adresi (gelismis, arayuzde yok). */
class UzakSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_uzak", Context.MODE_PRIVATE)

    private val _enabled = MutableStateFlow(prefs.getBoolean(KEY_ON, true))
    val enabled: StateFlow<Boolean> = _enabled.asStateFlow()

    fun setEnabled(on: Boolean) {
        prefs.edit().putBoolean(KEY_ON, on).apply()
        _enabled.value = on
    }

    /** Bulut oda site adresi (Mac'in `bulut.site` ayariyla ayni). */
    val site: String get() = prefs.getString(KEY_SITE, null)?.takeIf { it.startsWith("http") } ?: UzakOda.VARSAYILAN_SITE

    private companion object {
        const val KEY_ON = "uzak_acik"
        const val KEY_SITE = "bulut_site"
    }
}
