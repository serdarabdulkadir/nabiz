package com.nabiz.android.kolay

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Bolum 18 anahtarlari (SharedPreferences). Varsayilanlar: pano/link/bul/medya/medya-tuslari/ekran-sormadan ACIK, ekran gonderme KAPALI. */
class KolaySettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nabiz_kolay", Context.MODE_PRIVATE)

    private fun flag(key: String, def: Boolean) = MutableStateFlow(prefs.getBoolean(key, def))
    private fun set(f: MutableStateFlow<Boolean>, key: String, on: Boolean) {
        prefs.edit().putBoolean(key, on).apply(); f.value = on
    }

    private val _pano = flag("pano", true)
    /** "Ortak pano". */
    val pano: StateFlow<Boolean> = _pano.asStateFlow()
    fun setPano(on: Boolean) = set(_pano, "pano", on)

    private val _link = flag("link_ac", true)
    /** "Mac'ten gelen linkleri aç". */
    val linkAc: StateFlow<Boolean> = _link.asStateFlow()
    fun setLinkAc(on: Boolean) = set(_link, "link_ac", on)

    private val _ekran = flag("ekran_gonder", false)
    /** "Ekran görüntülerini karşıya gönder". */
    val ekranGonder: StateFlow<Boolean> = _ekran.asStateFlow()
    fun setEkranGonder(on: Boolean) = set(_ekran, "ekran_gonder", on)

    private val _ekranSormadan = flag("ekran_sormadan", true)
    /** "Gelen ekran görüntülerini sormadan kaydet" (yalnız `oto:"ekran"`). */
    val ekranSormadan: StateFlow<Boolean> = _ekranSormadan.asStateFlow()
    fun setEkranSormadan(on: Boolean) = set(_ekranSormadan, "ekran_sormadan", on)

    private val _bul = flag("bul", true)
    /** "Mac telefonumu çaldırabilsin". */
    val bul: StateFlow<Boolean> = _bul.asStateFlow()
    fun setBul(on: Boolean) = set(_bul, "bul", on)

    private val _medya = flag("medya", true)
    /** "Medya durumunu Mac'e gönder ve Mac'ten kumanda al". */
    val medya: StateFlow<Boolean> = _medya.asStateFlow()
    fun setMedya(on: Boolean) = set(_medya, "medya", on)

    private val _medyaTus = flag("medya_tus", true)
    /** "Medya tuşları çalan cihazı yönetsin" (18.7). */
    val medyaTus: StateFlow<Boolean> = _medyaTus.asStateFlow()
    fun setMedyaTus(on: Boolean) = set(_medyaTus, "medya_tus", on)
}
