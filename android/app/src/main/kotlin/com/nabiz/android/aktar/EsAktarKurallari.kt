package com.nabiz.android.aktar

import com.nabiz.android.dosya.MacDosyaMantik
import com.nabiz.android.peer.EsId
import java.util.concurrent.ConcurrentHashMap

// Bolum 26.5: es basina Aktar kurallari (saf, JVM testli).

interface EsSahipli { val es: EsId }

/** `aid` -> calisan aktarim. `aid` teklifin geldigi / gittigi ese baglidir. */
class EsAktarlari<T : EsSahipli> {
    private val m = ConcurrentHashMap<String, T>()
    /** Kullanici eylemleri icin (kaynak es yok). */
    operator fun get(aid: String): T? = m[aid]
    operator fun set(aid: String, v: T) { m[aid] = v }
    /** Karsidan gelen mesaj icin: baska esten ayni `aid` yok sayilir. */
    fun gelen(es: EsId, aid: String): T? = m[aid]?.takeIf { it.es == es }
    fun containsKey(aid: String) = m.containsKey(aid)
    val size: Int get() = m.size
    val keys: Set<String> get() = m.keys
    fun remove(aid: String) { m.remove(aid) }
}

/** Telefonun kendi istegi (`oto:"istek"` onaysiz kabul) yalniz istegin GITTIGI es icin gecerlidir. */
class IstekPencereleri {
    private val an = ConcurrentHashMap<EsId, Long>()
    fun yapildi(es: EsId, simdiMs: Long) { an[es] = simdiMs }
    fun gecerli(es: EsId, simdiMs: Long): Boolean = MacDosyaMantik.istekGecerli(simdiMs, an[es] ?: 0L)
}
