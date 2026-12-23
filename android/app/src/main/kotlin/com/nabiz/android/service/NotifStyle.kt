package com.nabiz.android.service

import com.nabiz.android.dil.tk
import com.nabiz.android.dil.t
import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Mac kartinin bildirim tasarimi. */
enum class NotifStyle(val key: String, val trLabel: String, val trDescription: String) {
    CANLI("canli", tk("Canlı"), tk("CPU ilerleme çubuğu")),
    UCLU("uclu", tk("Üçlü"), tk("CPU, RAM ve Disk için üç ayrı çubuk")),
    KOMPAKT("kompakt", tk("Kompakt"), tk("Tek satır, ilerleme çubuğu yok")),
    AYRINTILI("ayrintili", tk("Ayrıntılı"), tk("Açılınca tüm satırlar")),
    PIL("pil", tk("Pil"), tk("Mac pili ve kalan süre"));

    /** Secili dilde ad ve aciklama (ham Turkce okunurken cevrilir). */
    val label: String get() = t(trLabel)
    val description: String get() = t(trDescription)

    companion object {
        fun fromKey(k: String?): NotifStyle = entries.firstOrNull { it.key == k } ?: CANLI
    }
}

/** Secilen tasarim SharedPreferences'ta; degisince akis yayar (bildirim hemen yeniden cizilir). */
class NotifSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_ui", Context.MODE_PRIVATE)
    private val _style = MutableStateFlow(NotifStyle.fromKey(prefs.getString("notif_style", null)))
    val style: StateFlow<NotifStyle> = _style.asStateFlow()

    fun set(s: NotifStyle) {
        prefs.edit().putString("notif_style", s.key).apply()
        _style.value = s
    }
}
