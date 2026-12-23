package com.nabiz.android.ui

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.tk
import com.nabiz.android.dil.t
import com.nabiz.android.alerts.AlertRule
import com.nabiz.android.alerts.Subject
import java.util.Locale

/** Ayarlar gruplari. `sub`: ikinci seviye alt sayfasi var (ana sayfada ozet satiri). */
enum class SettingsPage(val trTitle: String, val trDesc: String, val sub: Boolean) {
    BAGLANTI(tk("Bağlantı"), tk("Mac ile eşleşme ve evin dışından erişim"), false),
    AKTAR(tk("Aktar"), tk("Mac ve yakındaki cihazlarla dosya alıp gönder"), true),
    PAYLAS(tk("Mac ile paylaş"), tk("Mac'in telefonda nelere erişeceği; hepsi baştan kapalı"), true),
    KOLAY(tk("Günlük kolaylıklar"), tk("Pano, link, ekran görüntüsü ve medya Mac ile ortak"), false),
    YEDEK(tk("Fotoğraf yedekleme"), tk("Yeni fotoğraf ve videolar aynı Wi-Fi'de Mac'e gider"), true),
    UYARI(tk("Uyarılar"), tk("Eşik aşılınca telefona bildirim gelir"), true),
    GORUNUM(tk("Görünüm"), tk("Mac kartının bildirimde nasıl göründüğü"), false),
    HAKKINDA(tk("Hakkında"), tk("Sürüm ve gizlilik"), false);

    /** Secili dilde (ham Turkce okunurken cevrilir; enum kurucusunda `t()` donar). */
    val title: String get() = t(trTitle)
    val desc: String get() = t(trDesc)
}

/** Aranabilir tek ayar. `id` ekrandaki satirin capasiyla aynidir. */
data class SettingEntry(val id: String, val page: SettingsPage, val trTitle: String, val trSub: String) {
    val title: String get() = t(trTitle)
    val sub: String get() = t(trSub)
}

/** Ayarlar aramasi: saf, JVM testli. */
object SettingsSearch {
    private val TR = Locale.forLanguageTag("tr")
    private val fold = mapOf('ı' to 'i', 'ş' to 's', 'ğ' to 'g', 'ü' to 'u', 'ö' to 'o', 'ç' to 'c', 'â' to 'a', 'î' to 'i', 'û' to 'u')

    /** Kucuk harf (Turkce), aksansiz, kesme isaretsiz, tek bosluk. */
    fun normalize(s: String): String =
        s.lowercase(TR).map { fold[it] ?: it }.joinToString("")
            .replace("'", "").replace("’", "")
            .split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")

    /** Her sozcuk baslikta ya da aciklamada gecmeli. Baslikla baslayanlar once, sonra baslikta gecenler. */
    fun filter(entries: List<SettingEntry>, query: String): List<SettingEntry> {
        val words = normalize(query).split(' ').filter { it.isNotEmpty() }
        if (words.isEmpty()) return emptyList()
        // Iki dilde de bulunur: Turkce ve Ingilizce baslik + aciklama birlikte aranir; siralama secili dilin basligina gore.
        return entries
            .map { it to normalize(it.title) }
            .filter { (e, ti) ->
                val hay = ti + " " + normalize(e.sub) + " " + normalize(e.trTitle) + " " + normalize(e.trSub) + " " +
                    normalize(Ceviri.ingilizce(e.trTitle)) + " " + normalize(Ceviri.ingilizce(e.trSub))
                words.all { hay.contains(it) }
            }
            .sortedBy { (_, ti) -> if (ti.startsWith(words.first())) 0 else if (words.all { ti.contains(it) }) 1 else 2 }
            .map { it.first }
    }

    /** Alt sayfa ozet satiri: "4 açık" / "Hepsi kapalı". */
    fun onSummary(on: Int): String = if (on <= 0) t("Hepsi kapalı") else t("%1\$s açık", on)

    fun pageId(p: SettingsPage) = "page_" + p.name.lowercase(Locale.ROOT)
    fun alertId(rule: AlertRule, s: Subject) = "uyari_" + s.key + "_" + rule.id

    /** Tum aranabilir ayarlar (grup basliklari dahil). */
    val all: List<SettingEntry> by lazy {
        val p = SettingsPage.entries.map { SettingEntry(pageId(it), it, it.trTitle, it.trDesc) }
        val alerts = Subject.entries.flatMap { s ->
            AlertRule.entries.filter { s in it.subjects }.map {
                SettingEntry(alertId(it, s), SettingsPage.UYARI, it.trAd, if (s == Subject.TELEFON) tk("Telefon uyarısı") else tk("Mac uyarısı"))
            }
        }
        p + base + alerts
    }

    /** Bu surumde ekranda olmayan ayarlar (Play surumu); aramada gosterilmez. */
    private fun surumdeYok(e: SettingEntry): Boolean = !com.nabiz.android.Surum.tam &&
        (e.id == "baloncuk" || e.id == "p_gecmis" || e.id == "p_dosya" || e.id == "p_sms" || e.id == "k_ekran" || e.page == SettingsPage.YEDEK)

    /** Arama listesi: `all` eksi bu surumde olmayanlar. */
    val gorunur: List<SettingEntry> by lazy { all.filterNot { surumdeYok(it) } }

    private val base = listOf(
        SettingEntry("qr_esles", SettingsPage.BAGLANTI, tk("Yeni Mac bağla (QR)"), tk("Mac'teki QR kodu okut")),
        SettingEntry("eslesme", SettingsPage.BAGLANTI, tk("Eşleşmeyi unut"), tk("Eşleşik Mac'i kaldır")),
        SettingEntry("uzak", SettingsPage.BAGLANTI, tk("Uzaktan erişim"), tk("Başka ağdayken şifreli bulut odasıyla bağlan")),
        SettingEntry("adres", SettingsPage.BAGLANTI, tk("Uzak adres"), tk("Tailscale ile evin dışından bağlan")),
        SettingEntry("pil", SettingsPage.BAGLANTI, tk("Arka planda çalışma"), tk("Pil kısıtı kalkınca bağlantı kopmaz")),
        SettingEntry("autostart", SettingsPage.BAGLANTI, tk("Otomatik başlatma"), tk("Xiaomi / HyperOS için aç")),

        SettingEntry("aktar_ac", SettingsPage.AKTAR, tk("Aktar'ı aç"), tk("Kapalıyken gelen teklifler reddedilir")),
        SettingEntry("aktar_oto", SettingsPage.AKTAR, tk("Eşleşmiş Mac'ten otomatik kabul"), tk("Sormadan alınır, Nabız klasörlerine kaydedilir")),
        SettingEntry("ls", SettingsPage.AKTAR, tk("LocalSend ile paylaş"), tk("Aynı ağdaki LocalSend cihazları; tanımadıkların onay ister")),
        SettingEntry("ls_strict", SettingsPage.AKTAR, tk("Yalnız şifreli bağlantı"), tk("Şifresiz (HTTP) istekler reddedilir")),
        SettingEntry("ls_auto", SettingsPage.AKTAR, tk("Tanımadıklardan sormadan al"), tk("Açıkken ağdaki herkes dosya bırakabilir")),
        SettingEntry("baloncuk", SettingsPage.AKTAR, tk("İstekleri baloncukta göster"), tk("Gelen istek ekranın üstünde kart olarak çıkar")),
        SettingEntry("tarayici", SettingsPage.AKTAR, tk("Tarayıcı cihazları"), tk("İzin verdiğin tarayıcılar")),

        SettingEntry("p_bildirim", SettingsPage.PAYLAS, tk("Bildirimler"), tk("Telefon bildirimleri Mac'te görünür")),
        SettingEntry("p_cagri", SettingsPage.PAYLAS, tk("Aramaları yönet"), tk("Mac'ten yanıtla, reddet, ara")),
        SettingEntry("p_kisi", SettingsPage.PAYLAS, tk("Kişiler"), tk("Kişi listesi ve arayan adı")),
        SettingEntry("p_gecmis", SettingsPage.PAYLAS, tk("Arama geçmişi"), tk("Son aramalar Mac'te")),
        SettingEntry("p_dosya", SettingsPage.PAYLAS, tk("Dosyalar"), tk("Mac'ten telefondaki dosyalara göz at")),
        SettingEntry("p_sms", SettingsPage.PAYLAS, "SMS", tk("Mesajları Mac'te oku ve yanıtla")),
        SettingEntry("p_konum", SettingsPage.PAYLAS, tk("Konum"), tk("Sorulunca tek seferlik; izlenmez, kaydedilmez")),
        SettingEntry("p_kilit", SettingsPage.PAYLAS, tk("Mac telefonu kilitleyebilsin"), tk("Yalnız ekranı kapatıp kilitler")),
        SettingEntry("p_sessiz", SettingsPage.PAYLAS, tk("Mac'ten sessiz mod"), tk("Rahatsız Etmeyin erişimi gerekir")),

        SettingEntry("k_pano", SettingsPage.KOLAY, tk("Ortak pano"), tk("Kopyaladığın metin ve resim Mac ile ortak")),
        SettingEntry("k_link", SettingsPage.KOLAY, tk("Mac'ten gelen linkleri aç"), tk("Uygulama kapalıysa bildirimle açılır")),
        SettingEntry("k_ekran", SettingsPage.KOLAY, tk("Ekran görüntülerini Mac'e gönder"), tk("Yeni ekran görüntüsü kendiliğinden gider")),
        SettingEntry("k_ekran_sor", SettingsPage.KOLAY, tk("Gelen ekran görüntülerini sormadan kaydet"), tk("Yalnız Mac'in kendiliğinden gönderdikleri")),
        SettingEntry("k_bul", SettingsPage.KOLAY, tk("Mac telefonumu çaldırabilsin"), tk("Sessizde bile çalar, fener yanıp söner")),
        SettingEntry("k_medya", SettingsPage.KOLAY, tk("Medya durumunu paylaş"), tk("Çalanı Mac'te gör ve kumanda et")),
        SettingEntry("k_medya_tus", SettingsPage.KOLAY, tk("Medya tuşları çalan cihazı yönetsin"), tk("Mac çalarken ses ve medya tuşları Mac'e gider")),
        SettingEntry("k_smartlock", SettingsPage.KOLAY, "Smart Lock", tk("Mac yakındayken kilit açık kalsın")),

        SettingEntry("y_ac", SettingsPage.YEDEK, tk("Fotoğrafları Mac'e yedekle"), tk("Orijinal kalitede; Mac'te kabul açık olmalı")),
        SettingEntry("y_sarj", SettingsPage.YEDEK, tk("Yalnız şarjdayken"), tk("Pil harcamadan yedekle")),
        SettingEntry("y_video", SettingsPage.YEDEK, tk("Videoları da yedekle"), tk("Kapalıyken yalnız fotoğraflar")),
        SettingEntry("y_album", SettingsPage.YEDEK, tk("Albümler"), tk("Hangi albümler yedeklensin")),

        SettingEntry("u_test", SettingsPage.UYARI, tk("Deneme bildirimi gönder"), tk("Uyarı kanalını sına")),

        SettingEntry("g_dil", SettingsPage.GORUNUM, tk("Dil"), tk("Sistem, Türkçe ya da English")),
        SettingEntry("g_tasarim", SettingsPage.GORUNUM, tk("Bildirim tasarımı"), tk("Mac kartının görünümü")),
        SettingEntry("g_canli", SettingsPage.GORUNUM, tk("Canlı güncellemeler"), tk("Kart durum çubuğunda canlı görünür")),
        SettingEntry("g_izin", SettingsPage.GORUNUM, tk("Bildirim izni"), tk("Mac kartı için gerekli")),

        SettingEntry("h_surum", SettingsPage.HAKKINDA, tk("Sürüm"), tk("Uygulama sürümü")),
        SettingEntry("h_gizlilik", SettingsPage.HAKKINDA, tk("Gizlilik"), tk("Veriler yalnız eşleşmiş Mac'e şifreli gider")),
    )

    /** id ile kayit (ekrandaki satir basligi/aciklamasi buradan gelir). */
    fun entry(id: String): SettingEntry = all.first { it.id == id }
}
