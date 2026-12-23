package com.nabiz.android.peer

import android.content.SharedPreferences
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/** Eski `pin_*`, `last_*`, `remote_address` alanlarindan es listesine tasima ve geri aynalama (plan bolum 2). */
class PeerStoreTasimaTest {
    private class Prefs : SharedPreferences {
        val m = HashMap<String, Any?>()
        override fun getAll() = m
        override fun getString(k: String, d: String?) = m[k] as String? ?: d
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(k: String, d: MutableSet<String>?) = m[k] as MutableSet<String>? ?: d
        override fun getInt(k: String, d: Int) = m[k] as Int? ?: d
        override fun getLong(k: String, d: Long) = m[k] as Long? ?: d
        override fun getFloat(k: String, d: Float) = m[k] as Float? ?: d
        override fun getBoolean(k: String, d: Boolean) = m[k] as Boolean? ?: d
        override fun contains(k: String) = k in m
        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            val ek = LinkedHashMap<String, Any?>()
            private fun koy(k: String, v: Any?) = apply { ek[k] = v }
            override fun putString(k: String, v: String?) = koy(k, v)
            override fun putStringSet(k: String, v: MutableSet<String>?) = koy(k, v)
            override fun putInt(k: String, v: Int) = koy(k, v)
            override fun putLong(k: String, v: Long) = koy(k, v)
            override fun putFloat(k: String, v: Float) = koy(k, v)
            override fun putBoolean(k: String, v: Boolean) = koy(k, v)
            override fun remove(k: String) = koy(k, null)
            override fun clear() = apply { m.clear() }
            override fun commit(): Boolean { ek.forEach { (k, v) -> if (v == null) m.remove(k) else m[k] = v }; return true }
            override fun apply() { commit() }
        }
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener) {}
    }

    private val a = P256.generate().second
    private val b = P256.generate().second
    private fun b64(x: ByteArray) = Base64.getEncoder().encodeToString(x)

    private fun eskiKurulum() = Prefs().apply {
        m["pin_id"] = "mac-1"; m["pin_name"] = "MacBook"; m["pin_pub"] = b64(a)
        m["last_id"] = "mac-1"; m["last_host"] = "10.0.0.5"; m["last_port"] = 47821
        m["remote_address"] = "mac.ornek.ts.net"; m["device_id"] = "d-1"; m["id_blob"] = "blob"
    }

    private fun depo(p: Prefs, izin: Map<String, Boolean> = mapOf("sms" to true, "bildirimler" to false)) = PeerStore(p, { izin }, { 100L })
    private fun liste(p: Prefs) = EsListesi.coz(p.m["esler"] as String)!!

    @After fun sinirGeriAl() { EsListesi.enFazla = 1 }

    @Test fun eskiAlanlarListeyeTasinirVeAynaKalir() {
        val p = eskiKurulum()
        val s = depo(p)
        val k = liste(p).birincilKayit!!
        assertArrayEquals(a, k.anahtar)
        assertEquals("mac-1", k.cihazId)
        assertEquals("10.0.0.5", k.sonHost); assertEquals(47821, k.sonPort)
        assertEquals("mac.ornek.ts.net", k.uzakAdres)
        assertTrue(k.izinli("sms") && k.izinli("durum") && k.izinli("aktar") && !k.izinli("bildirimler"))
        assertEquals(p.m["esler"], p.m["esler_yedek"])
        assertEquals("mac-1", p.m["pin_id"]); assertEquals(b64(a), p.m["pin_pub"]); assertEquals("10.0.0.5", p.m["last_host"])
        assertEquals("d-1", p.m["device_id"]); assertEquals("blob", p.m["id_blob"])
        assertEquals("MacBook", s.eslesen!!.name)
        // Ikinci acilis bir sey degistirmez.
        val once = HashMap(p.m)
        depo(p)
        assertEquals(once, p.m)
    }

    @Test fun eskiSurumdeDegisenAlanlarGeriYuklemedeAlinir() {
        val p = eskiKurulum()
        depo(p)
        p.m["remote_address"] = "yeni.adres"; p.m["last_host"] = "10.0.0.9"
        val s = depo(p)
        assertEquals("yeni.adres", liste(p).birincilKayit!!.uzakAdres)
        assertEquals("10.0.0.9", s.lastMac!!.host)
        assertEquals("yeni.adres", s.remoteAddress)
    }

    @Test fun tekEsliEslesmeEskisininYeriniAlirVeUzakAdresKalir() {
        val p = eskiKurulum()
        val s = depo(p)
        s.pin(PinnedMac("mac-2", "Mini", b))
        val l = liste(p)
        assertEquals(1, l.esler.size)
        assertArrayEquals(b, l.birincil)
        assertEquals("mac.ornek.ts.net", l.birincilKayit!!.uzakAdres)
        assertTrue(l.birincilKayit!!.izinli("sms"))
        assertEquals("mac-2", p.m["pin_id"]); assertNull(p.m["last_host"])
        assertEquals("Mini", s.eslesen!!.name)
    }

    @Test fun unutHerKopyadanSilerVeDirilmez() {
        val p = eskiKurulum()
        val s = depo(p)
        s.unpin()
        for (k in listOf("esler", "esler_yedek", "pin_id", "pin_pub", "pin_name", "last_id", "last_host", "last_port")) assertNull(k, p.m[k])
        assertEquals("mac.ornek.ts.net", p.m["remote_address"])
        assertNull(s.eslesen)
        assertNull(depo(p).eslesen)
    }

    @Test fun eskiSurumdeUnutulanEsListedenDuser() {
        val p = eskiKurulum()
        depo(p)
        listOf("pin_id", "pin_pub", "pin_name", "last_id", "last_host", "last_port").forEach { p.m.remove(it) }
        assertNull(depo(p).eslesen)
        assertNull(p.m["esler"])
    }

    @Test fun bozukListeSaklanirVeEskiPineDusulur() {
        val p = eskiKurulum()
        p.m["esler"] = "{bozuk"
        assertNotNull(depo(p).eslesen)
        assertEquals("{bozuk", p.m["esler.bozuk"])
        assertNotNull(liste(p).birincilKayit)
    }

    @Test fun cokEsliDurumdaYeniEsKapaliIzinlerleGelir() {
        val p = eskiKurulum()
        val s = depo(p)
        EsListesi.enFazla = 8
        s.pin(PinnedMac("mac-2", "Mini", b))
        assertArrayEquals(a, liste(p).birincil)
        assertTrue(s.esIzinli(EsId.of(a), "sms"))
        assertTrue(s.esIzinli(EsId.of(b), "aktar"))
        for (k in listOf("sms", "bildirimler", "pano", "kamera", "otoKabul")) assertTrue(k, !s.esIzinli(EsId.of(b), k))
    }
}
