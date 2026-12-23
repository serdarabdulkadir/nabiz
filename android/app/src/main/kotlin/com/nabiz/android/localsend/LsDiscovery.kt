package com.nabiz.android.localsend

import android.util.Log
import java.net.DatagramPacket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * LocalSend kesfi: UDP coklu yayin 224.0.0.167:53317. Acilista ve 10 sn'de bir duyuru (`announce:true`); duyuru alinca
 * once HTTP /register ile yanit, olmazsa coklu yayin `announce:false`. 60 sn gorulmeyen cihaz listeden duser.
 * `WifiManager.MulticastLock` cagiran tarafta tutulur.
 */
class LsDiscovery(
    private val self: () -> LsInfo,
    private val list: LsDeviceList,
    private val onChange: () -> Unit,
    private val now: () -> Long = System::currentTimeMillis,
) {
    @Volatile private var socket: MulticastSocket? = null
    @Volatile private var stopped = true
    /** Duyuru yanitlari: sinirli havuz ve kuyruk (tasan atilir), ayrica IP / parmak izi basina hiz siniri. */
    @Volatile private var replies: ThreadPoolExecutor? = null
    private val replyLimit = LsRateLimit()
    private val group: InetAddress = InetAddress.getByName(LS_GROUP)

    @Synchronized fun start(): Boolean {
        if (socket != null) return true
        val s = try {
            MulticastSocket(null).apply {
                reuseAddress = true
                bind(InetSocketAddress(LS_PORT))
                timeToLive = 1
            }
        } catch (e: Exception) {
            Log.w("NabizLocalSend", "UDP acilamadi", e)
            return false
        }
        for (ni in nets()) try { s.joinGroup(InetSocketAddress(group, LS_PORT), ni) } catch (_: Exception) { }
        socket = s
        stopped = false
        replies = ThreadPoolExecutor(
            2, 2, 30, TimeUnit.SECONDS, ArrayBlockingQueue(16),
            { r -> Thread(r, "nabiz-ls-reply").apply { isDaemon = true } }, ThreadPoolExecutor.DiscardPolicy(),
        ).apply { allowCoreThreadTimeOut(true) }
        Thread({ receiveLoop(s) }, "nabiz-ls-udp").apply { isDaemon = true }.start()
        Thread({ tickLoop(s) }, "nabiz-ls-tick").apply { isDaemon = true }.start()
        return true
    }

    @Synchronized fun stop() {
        stopped = true
        try { socket?.close() } catch (_: Exception) { }
        socket = null
        replies?.shutdownNow()
        replies = null
        list.clear()
        onChange()
    }

    /** Hemen duyuru (arayuz acilinca / yeniden ara). */
    fun announceNow() {
        val s = socket ?: return
        Thread { announce(s, true) }.apply { isDaemon = true }.start()
    }

    private fun nets(): List<NetworkInterface> = try {
        NetworkInterface.getNetworkInterfaces().toList().filter { ni ->
            ni.isUp && !ni.isLoopback && ni.supportsMulticast() && ni.interfaceAddresses.any { it.address is Inet4Address }
        }
    } catch (_: Exception) { emptyList() }

    private fun announce(s: MulticastSocket, announce: Boolean) {
        val data = LsJson.encodeInfo(self(), announce).toByteArray(Charsets.UTF_8)
        synchronized(s) {
            for (ni in nets()) try {
                s.networkInterface = ni
                s.send(DatagramPacket(data, data.size, group, LS_PORT))
            } catch (_: Exception) { }
        }
    }

    private fun tickLoop(s: MulticastSocket) {
        var n = 0
        while (!stopped && socket === s) {
            announce(s, true)
            // Ilk acilista hizli tekrar: ilk paket kacarsa liste bos kalmasin.
            try { Thread.sleep(if (n++ < 2) 2_000 else 10_000) } catch (_: InterruptedException) { return }
            if (list.prune(now())) onChange()
        }
    }

    private fun receiveLoop(s: MulticastSocket) {
        val buf = ByteArray(16 * 1024)
        while (!stopped && !s.isClosed) {
            try {
                val p = DatagramPacket(buf, buf.size)
                s.receive(p)
                val (info, announce) = try {
                    LsJson.decodeInfoText(String(p.data, 0, p.length, Charsets.UTF_8))
                } catch (_: Exception) { continue }
                val ip = p.address.hostAddress?.substringBefore('%') ?: continue
                if (info.fingerprint.equals(self().fingerprint, ignoreCase = true)) continue
                val isNew = list.seen(info, ip, now())
                if (isNew) onChange()
                if (announce == true && replyLimit.allow(now(), "ip:$ip", "fp:${info.fingerprint.lowercase()}")) {
                    replies?.execute { reply(s, info, ip) }
                }
            } catch (_: Exception) { if (s.isClosed) break }
        }
    }

    private fun reply(s: MulticastSocket, remote: LsInfo, ip: String) {
        val ok = try {
            val dev = LsDevice(remote, ip, now())
            val body = LsJson.encodeInfo(self()).toByteArray(Charsets.UTF_8)
            val c = LsTls.open(lsBaseUrl(dev, "register"), remote.fingerprint)
            try {
                c.connectTimeout = 3_000; c.readTimeout = 3_000
                c.requestMethod = "POST"
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.setFixedLengthStreamingMode(body.size)
                c.outputStream.use { it.write(body) }
                c.responseCode == 200
            } finally { c.disconnect() }
        } catch (_: Exception) { false }
        if (!ok) announce(s, false)
    }
}
