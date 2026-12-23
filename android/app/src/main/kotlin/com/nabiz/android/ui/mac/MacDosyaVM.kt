package com.nabiz.android.ui.mac

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.nabiz.android.NabizApp
import com.nabiz.android.dosya.KucukOnbellek
import com.nabiz.android.dosya.MacDosyaMantik
import com.nabiz.android.peer.DosyaOge
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.MacDosyaIste
import com.nabiz.android.peer.MacDosyaOnizle
import com.nabiz.android.peer.MacDosyaOnizleme
import com.nabiz.android.peer.MacDosyaKucuk
import com.nabiz.android.peer.MacDosyaListe
import com.nabiz.android.peer.MacDosyaSayfa
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Bolum 23.2: "Mac'in dosyalari" durumu. Kucuk resimler yalniz bellekte. */
class MacDosyaVM(private val app: NabizApp) : ViewModel() {
    data class Durum(
        val yol: String = "", val ogeler: List<DosyaOge> = emptyList(), val toplam: Int = 0,
        val yukleniyor: Boolean = false, val hata: String? = null, val kesildi: Boolean = false,
    )

    private val _durum = MutableStateFlow(Durum())
    val durum: StateFlow<Durum> = _durum.asStateFlow()
    private val _secili = MutableStateFlow<Set<String>>(emptySet())
    val secili: StateFlow<Set<String>> = _secili.asStateFlow()
    /** Her yeni kucuk resimde artar (yeniden cizim tetigi). */
    private val _kucukSurum = MutableStateFlow(0)
    val kucukSurum: StateFlow<Int> = _kucukSurum.asStateFlow()
    val onbellek = KucukOnbellek<ImageBitmap>()
    private val bekleyenKucuk = HashSet<String>()
    @Volatile private var listeId: Long? = null
    private var zamanAsimi: Job? = null
    private var basladi = false

    init {
        viewModelScope.launch {
            app.client.dalga3b.collect { (_, m) ->
                when (m) {
                    is MacDosyaSayfa -> sayfa(m)
                    is MacDosyaKucuk -> kucuk(m)
                    is MacDosyaOnizleme -> onizleme(m)
                    else -> {}
                }
            }
        }
        viewModelScope.launch {
            app.client.hatalar.collect { (_, e) ->
                val oy = e.id?.let { id -> synchronized(onizlemeIdleri) { onizlemeIdleri.remove(id) } }
                if (oy != null) _onizlemeler.update { it + (oy to Onizleme(hata = e.kod)) }
                if (e.id != null && e.id == listeId) {
                    zamanAsimi?.cancel()
                    _durum.update { it.copy(yukleniyor = false, hata = e.kod) }
                }
            }
        }
    }

    fun baslat() { if (!basladi) { basladi = true; ac("") } }

    fun ac(yol: String) {
        _secili.value = emptySet()
        _durum.value = Durum(yol = yol, yukleniyor = true)
        iste(yol, 0)
    }

    fun yenile() = ac(_durum.value.yol)

    private fun iste(yol: String, ofset: Int) {
        if (app.client.state.value.phase != LinkPhase.READY) {
            _durum.update { it.copy(yukleniyor = false, hata = "bagli_degil") }; return
        }
        val id = app.client.newRequestId()
        listeId = id
        yolla(MacDosyaListe(yol, ofset, MacDosyaMantik.SAYFA, id))
        zamanAsimi?.cancel()
        zamanAsimi = viewModelScope.launch {
            delay(15_000)
            if (listeId == id) _durum.update { if (it.yukleniyor) it.copy(yukleniyor = false, hata = "zaman_asimi") else it }
        }
    }

    private fun sayfa(m: MacDosyaSayfa) {
        val d = _durum.value
        if (m.yol != d.yol || (m.id != null && m.id != listeId)) return
        zamanAsimi?.cancel()
        val ogeler = if (m.ofset == 0) m.ogeler else d.ogeler + m.ogeler
        val sonraki = MacDosyaMantik.sonrakiOfset(ogeler.size, m.son || m.ogeler.isEmpty())
        _durum.value = d.copy(ogeler = ogeler, toplam = m.toplam, yukleniyor = sonraki != null, hata = null, kesildi = sonraki == null && !m.son && ogeler.size < m.toplam)
        if (sonraki != null) iste(d.yol, sonraki)
    }

    fun kucukIste(o: DosyaOge) {
        if (!MacDosyaMantik.kucukUygun(o)) return
        val yol = MacDosyaMantik.birlestir(_durum.value.yol, o.ad)
        synchronized(bekleyenKucuk) { if (onbellek.var_(yol) || !bekleyenKucuk.add(yol)) return }
        yolla(MacDosyaKucuk(yol))
    }

    private fun kucuk(m: MacDosyaKucuk) {
        val b64 = m.jpeg ?: return
        viewModelScope.launch {
            val bmp = withContext(Dispatchers.Default) {
                try { Base64.decode(b64, Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap() } catch (_: Exception) { null }
            } ?: return@launch
            onbellek.koy(m.yol, bmp)
            synchronized(bekleyenKucuk) { bekleyenKucuk.remove(m.yol) }
            _kucukSurum.update { it + 1 }
        }
    }

    /** Tam boy onizleme (duzeltme spesifikasyonu B). `bitmap` null + `hata` null = yukleniyor. */
    data class Onizleme(val bitmap: ImageBitmap? = null, val jpeg: ByteArray? = null, val tur: String? = null, val sayfa: Int? = null, val hata: String? = null)
    private val _onizlemeler = MutableStateFlow<Map<String, Onizleme>>(emptyMap())
    val onizlemeler: StateFlow<Map<String, Onizleme>> = _onizlemeler.asStateFlow()
    private val onizlemeIdleri = HashMap<Long, String>()

    fun onizleIste(yol: String, en: Int = 2048) {
        val o = _onizlemeler.value[yol]
        if (o != null && (o.bitmap != null || o.hata == null)) return
        if (app.client.state.value.phase != LinkPhase.READY) { _onizlemeler.update { it + (yol to Onizleme(hata = "bagli_degil")) }; return }
        val id = app.client.newRequestId()
        synchronized(onizlemeIdleri) { onizlemeIdleri[id] = yol }
        _onizlemeler.update { it + (yol to Onizleme()) }
        yolla(MacDosyaOnizle(yol, en, id))
        viewModelScope.launch {
            kotlinx.coroutines.delay(20_000)
            if (_onizlemeler.value[yol]?.let { it.bitmap == null && it.hata == null } == true) _onizlemeler.update { it + (yol to Onizleme(hata = "zaman_asimi")) }
        }
    }

    private fun onizleme(m: MacDosyaOnizleme) {
        viewModelScope.launch {
            val b = withContext(Dispatchers.Default) { try { Base64.decode(m.jpeg, Base64.DEFAULT) } catch (_: Exception) { null } }
            val bmp = b?.let { withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } }
            m.id?.let { id -> synchronized(onizlemeIdleri) { onizlemeIdleri.remove(id) } }
            // Bellek: en cok 6 onizleme tutulur (son eklenenler).
            _onizlemeler.update { (it - m.yol).entries.toList().takeLast(5).associate { e -> e.key to e.value } + (m.yol to if (bmp != null) Onizleme(bmp, b, m.tur, m.sayfa) else Onizleme(hata = "bozuk")) }
        }
    }

    private fun yolla(m: com.nabiz.android.peer.PeerMessage) { app.client.hedef?.let { app.client.send(it, m) } }

    /** Tek dosyayi Mac'ten iste (onizleyicideki Indir). */
    fun indirTek(yol: String): Boolean {
        val es = app.client.hedef ?: return false
        app.aktar.istekYapildi(es)
        app.client.send(es, MacDosyaIste(listOf(yol), app.client.newRequestId()))
        return true
    }

    fun secimDegistir(o: DosyaOge) {
        val yol = MacDosyaMantik.birlestir(_durum.value.yol, o.ad)
        _secili.update { if (yol in it) it - yol else it + yol }
    }

    fun secimiKaldir() { _secili.value = emptySet() }

    /** Secilenleri Mac'ten iste: Mac Aktar ile `oto:"istek"` yollar, telefon 60 sn icinde sormadan kabul eder. */
    fun indir(): Boolean {
        val yollar = _secili.value.toList()
        val es = app.client.hedef
        if (yollar.isEmpty() || es == null) return false
        app.aktar.istekYapildi(es)
        app.client.send(es, MacDosyaIste(yollar.take(200), app.client.newRequestId()))
        _secili.value = emptySet()
        return true
    }
}
