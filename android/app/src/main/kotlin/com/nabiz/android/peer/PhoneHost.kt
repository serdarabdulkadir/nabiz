package com.nabiz.android.peer

/**
 * Telefon ozellikleri (arama, kisi, bildirim) icin NabizClient'in konustugu arayuz.
 * Gercek uygulama `phone.PhoneFeatures`; client yalniz oturum akisini ve yonlendirmeyi bilir.
 */
interface PhoneHost {
    /** Oturum kurulurken: oturum basina tutulan onbellekler (ikon, duyurulan bildirimler) sifirlanir. */
    fun onSessionStart(es: EsId)
    fun permState(es: EsId): PeerMessage.PermState
    /** Mevcut arama durumu (bosta olabilir; cagriYonetimi kapaliysa her zaman bosta). */
    fun callState(es: EsId): PeerMessage.CallState
    /** Bildirimler kapali ya da erisim yoksa null. */
    fun notifList(es: EsId): List<PhoneNotif>?
    /** mac->tel isteklerini isler; izin yoksa ayni id ile `error` {izin_yok}. Donenler yalniz isteyen ese yollanir. */
    suspend fun handle(es: EsId, m: PeerMessage): List<PeerMessage>
}
