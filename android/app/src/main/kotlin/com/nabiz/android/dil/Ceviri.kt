package com.nabiz.android.dil

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Uygulama dili ve cevirisi. Saf Kotlin (android.* yok): JVM testleri ve masaustu ayni dosyayi kullanir.
 * Kaynak dil Turkcedir ve kodda `t("...")` ile durur; Ingilizce karsiliklar `EnMetin` tablosundadir.
 * Docs: docs/ceviri.md. Donma tuzagi: enum kurucusu, ust duzey val, object alani ve companion sabiti icinde `t()`
 * CAGRILMAZ (dil degisince eski kalir); ham Turkce `tk()` ile saklanir, okundugu yerde `t(...)` ile cevrilir.
 */
object Ceviri {
    /** "tr" ya da "en". Varsayilan "tr": JVM testleri Turkce cikti beklemeye devam eder. */
    @Volatile var dil: String = "tr"

    val tr: Boolean get() = dil == "tr"

    /** Secili dilin yerel ayari (sayi, tarih, buyuk/kucuk harf). */
    val yerel: Locale get() = if (tr) Locale.forLanguageTag("tr-TR") else Locale.ENGLISH

    /** Cihaz dili Turkce ise "tr", baska her dilde "en". */
    fun dilKodu(sistemDili: String?): String = if (sistemDili?.lowercase(Locale.ROOT)?.startsWith("tr") == true) "tr" else "en"

    /** Turkce anahtarin Ingilizce karsiligi (tabloda yoksa Turkcesi). Arama icin iki dilde eslesme saglar. */
    fun ingilizce(trMetin: String): String = EnMetin.tablo[trMetin] ?: trMetin

    /** Secili dilde metin. */
    fun cevir(trMetin: String): String = if (tr) trMetin else EnMetin.tablo[trMetin] ?: trMetin

    /** Yuzde: Turkce "%45", Ingilizce "45%". */
    fun yuzde(n: Int): String = if (tr) "%$n" else "$n%"
    fun yuzde(n: Long): String = if (tr) "%$n" else "$n%"

    /** Ondalik: Turkce "1,5", Ingilizce "1.5". */
    fun ondalik(d: Double, basamak: Int = 1): String = String.format(yerel, "%.${basamak}f", d)

    /** Tarih / saat; kalip SimpleDateFormat kalibi ("d MMM yyyy HH:mm"). */
    fun tarih(ms: Long, kalip: String): String = SimpleDateFormat(kalip, yerel).format(Date(ms))

    /** "1 dosya" / "3 dosya"; Ingilizce "1 file" / "3 files". */
    fun dosya(n: Int): String = if (n == 1) t("1 dosya") else t("%1\$s dosya", n)
}

/** Secili dilde metin. `tr` Turkce kaynak metindir; yer tutucular `%1$s`, `%2$s`... */
fun t(tr: String, vararg a: Any?): String {
    val m = Ceviri.cevir(tr)
    return if (a.isEmpty()) m else String.format(Ceviri.yerel, m, *a)
}

/** Cevirilecek ham Turkce anahtar (donma tuzagi olan yerlerde saklanir, okunurken `t(x)` ile cevrilir). */
fun tk(tr: String): String = tr
