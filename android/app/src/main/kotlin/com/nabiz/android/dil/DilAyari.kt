package com.nabiz.android.dil

import android.app.Activity
import android.app.LocaleManager
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import android.os.LocaleList

/**
 * Uygulama dili ayari (Android tarafi). Secenekler: "sistem" (cihaz dili Turkce ise tr, degilse en), "tr", "en".
 * Android 13+: LocaleManager (sistemin uygulama dili ayariyla ortak, res/xml/locales_config.xml);
 * oncesinde kendi tercihimiz (SharedPreferences) + `recreate()`. Docs: docs/ceviri.md.
 */
object DilAyari {
    const val SISTEM = "sistem"
    private const val PREFS = "nabiz_ui"
    private const val ANAHTAR = "dil_secimi"

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Gorunen secim: "sistem" | "tr" | "en". */
    fun secim(ctx: Context): String {
        if (Build.VERSION.SDK_INT >= 33) {
            val l = ctx.applicationContext.getSystemService(LocaleManager::class.java).applicationLocales
            return if (l.isEmpty) SISTEM else if (l[0].language == "tr") "tr" else "en"
        }
        return prefs(ctx).getString(ANAHTAR, SISTEM) ?: SISTEM
    }

    /** `Ceviri.dil`i ayarlar. Uygulama baslarken ve yapilandirma degisince cagrilir. */
    fun uygula(ctx: Context) {
        val s = secim(ctx)
        Ceviri.dil = when (s) {
            "tr" -> "tr"
            "en" -> "en"
            else -> Ceviri.dilKodu(ctx.resources.configuration.locales[0]?.language)
        }
    }

    /** Secimi kaydeder ve uygular; etkinlik varsa yeniden cizer (13+ sistem zaten yapilandirmayi degistirir). */
    fun sec(ctx: Context, secim: String) {
        if (Build.VERSION.SDK_INT >= 33) {
            val tag = if (secim == SISTEM) "" else secim
            ctx.applicationContext.getSystemService(LocaleManager::class.java).applicationLocales = LocaleList.forLanguageTags(tag)
            uygula(ctx)
            (ctx.applicationContext as? com.nabiz.android.NabizApp)?.dilDegisti()
            return
        }
        prefs(ctx).edit().putString(ANAHTAR, secim).apply()
        uygula(ctx)
        (ctx as? Activity ?: bul(ctx))?.recreate()
        (ctx.applicationContext as? com.nabiz.android.NabizApp)?.dilDegisti()
    }

    private fun bul(ctx: Context): Activity? {
        var c: Context? = ctx
        while (c is ContextWrapper) { if (c is Activity) return c; c = c.baseContext }
        return null
    }
}
