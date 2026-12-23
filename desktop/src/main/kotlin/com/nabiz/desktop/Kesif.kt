package com.nabiz.desktop

import com.nabiz.android.peer.PeerJson
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.SocketTimeoutException
import javax.jmdns.JmmDNS
import javax.jmdns.ServiceInfo
import kotlin.concurrent.thread

/** UDP kesif paketleri (protokol bolum 11). Saf; JVM testli. */
object KesifCodec {
    const val PORT = 47822

    fun isRequest(data: ByteArray, len: Int): Boolean = try {
        val m = PeerJson.parse(String(data, 0, len, Charsets.UTF_8)) as? Map<*, *>
        m != null && m["t"] == "kesif" && (m["v"] as? Number)?.toLong() == 1L
    } catch (_: Exception) { false }

    fun reply(id: String, name: String, port: Int): ByteArray =
        PeerJson.write(mapOf("t" to "kesif.yanit", "v" to 1, "id" to id, "ad" to name, "port" to port)).toByteArray(Charsets.UTF_8)
}

/** UDP 47822 dinler, `kesif` istegine gonderene unicast yanit verir. Port acilamazsa yalniz mDNS kalir. */
class UdpYanitlayici(private val id: String, private val name: String, private val tcpPort: () -> Int) {
    @Volatile private var sock: DatagramSocket? = null

    fun start() {
        val s = try {
            DatagramSocket(null).apply { reuseAddress = true; soTimeout = 1000; bind(InetSocketAddress(KesifCodec.PORT)) }
        } catch (_: Exception) { return }
        sock = s
        thread(isDaemon = true, name = "udp-kesif") {
            val buf = ByteArray(2048)
            while (!s.isClosed) {
                val p = DatagramPacket(buf, buf.size)
                try { s.receive(p) } catch (_: SocketTimeoutException) { continue } catch (_: Exception) { break }
                if (!KesifCodec.isRequest(p.data, p.length)) continue
                val r = KesifCodec.reply(id, name, tcpPort())
                try { s.send(DatagramPacket(r, r.size, p.socketAddress)) } catch (_: Exception) { }
            }
        }
    }

    fun stop() { sock?.close() }
}

/** Bonjour/mDNS yayini `_nabiz._tcp` (bolum 1): TXT ad, surum=1, id. Tum arayuzlerde (JmmDNS). */
class MdnsYayin(private val id: String, private val name: String) {
    private var mdns: JmmDNS? = null

    fun start(port: Int) {
        thread(isDaemon = true, name = "mdns") {
            try {
                val m = JmmDNS.Factory.getInstance()
                mdns = m
                val info = ServiceInfo.create("_nabiz._tcp.local.", name, port, 0, 0, mapOf("ad" to name, "surum" to "1", "id" to id))
                m.registerService(info)
            } catch (_: Exception) { }
        }
    }

    fun stop() {
        try { mdns?.unregisterAllServices(); mdns?.close() } catch (_: Exception) { }
    }
}
