package com.nabiz.desktop

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.io.File
import java.util.Properties

/** Kullanici ayarlari (veri klasorunde ayarlar.properties). Varsayilanlar protokol bolum 13/18 ile ayni. */
data class AyarDegerleri(
    /** Bolum 18.1 Ortak pano (varsayilan ACIK). */
    val ortakPano: Boolean = true,
    /** Bolum 18.2 gelen linki ac (varsayilan ACIK). */
    val linkAc: Boolean = true,
    /** Bolum 13 Aktar alma (varsayilan ACIK). */
    val aktar: Boolean = true,
    /** Gelen dosyalari sormadan kabul et (varsayilan KAPALI). */
    val otoKabul: Boolean = false,
    /** Bolum 18.3: gelen ekran goruntulerini sormadan kaydet (varsayilan ACIK, yalniz oto:"ekran"). */
    val ekranOtoKabul: Boolean = true,
    /** Tema: "sistem" / "koyu" / "acik". */
    val tema: String = "sistem",
)

class Ayarlar(dir: File = Platform.dataDir) {
    private val file = File(dir, "ayarlar.properties")
    private val _state = MutableStateFlow(load())
    val state: StateFlow<AyarDegerleri> = _state
    val value: AyarDegerleri get() = _state.value

    private fun load(): AyarDegerleri {
        val d = AyarDegerleri()
        if (!file.isFile) return d
        val p = try { Properties().apply { file.inputStream().use { load(it) } } } catch (_: Exception) { return d }
        fun b(k: String, def: Boolean) = p.getProperty(k)?.toBooleanStrictOrNull() ?: def
        return AyarDegerleri(
            ortakPano = b("ortakPano", d.ortakPano), linkAc = b("linkAc", d.linkAc), aktar = b("aktar", d.aktar),
            otoKabul = b("otoKabul", d.otoKabul), ekranOtoKabul = b("ekranOtoKabul", d.ekranOtoKabul),
            tema = p.getProperty("tema")?.takeIf { it in setOf("sistem", "koyu", "acik") } ?: d.tema,
        )
    }

    @Synchronized
    fun update(f: (AyarDegerleri) -> AyarDegerleri) {
        val v = f(_state.value)
        _state.value = v
        val p = Properties().apply {
            setProperty("ortakPano", v.ortakPano.toString()); setProperty("linkAc", v.linkAc.toString())
            setProperty("aktar", v.aktar.toString()); setProperty("otoKabul", v.otoKabul.toString())
            setProperty("ekranOtoKabul", v.ekranOtoKabul.toString()); setProperty("tema", v.tema)
        }
        try { file.outputStream().use { p.store(it, null) } } catch (_: Exception) { }
    }
}
