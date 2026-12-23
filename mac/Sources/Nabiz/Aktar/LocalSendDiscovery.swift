// LocalSend kesfi: UDP coklu yayin 224.0.0.167:53317 (BSD soket; macOS'ta multicast entitlement gerekmez, yerel ag izni sorulabilir).
// Acilista ve 10 sn'de bir `announce:true` duyuru; gelen duyurular `onDevice` ile bildirilir (kendi fingerprint'imiz atlanir).
// Protokol: docs/protokol.md bolum 15.
import Foundation
import Darwin
import os
import NabizCore

final class LsDiscovery: @unchecked Sendable {
    private let selfInfo: @Sendable () -> LsInfo
    /// (bilgi, kaynak IPv4, duyuru mu). Arka plan is parcaciklarindan cagrilir.
    private let onDevice: @Sendable (LsInfo, String, Bool) -> Void
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var running = false
    private var generation = 0

    init(selfInfo: @escaping @Sendable () -> LsInfo, onDevice: @escaping @Sendable (LsInfo, String, Bool) -> Void) {
        self.selfInfo = selfInfo; self.onDevice = onDevice
    }

    // MARK: Yasam dongusu

    /// Soket acilamazsa (port baska uygulamada) false.
    func start() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !running else { return true }
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0 else { return false }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(s, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(LsConst.port).bigEndian)
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { close(s); return false }
        var ttl: UInt8 = 1
        setsockopt(s, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
        var loop: UInt8 = 1
        setsockopt(s, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        fd = s
        running = true
        generation += 1
        let gen = generation
        Self.join(s)
        Thread.detachNewThread { [self] in receiveLoop(s, gen) }
        Thread.detachNewThread { [self] in tickLoop(s, gen) }
        return true
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        running = false          // dongulerden cikinca receiveLoop soketi kapatir
    }

    func announceNow() {
        lock.lock(); let s = running ? fd : -1; lock.unlock()
        guard s >= 0 else { return }
        DispatchQueue.global(qos: .utility).async { [self] in announce(s, true) }
    }

    private func isCurrent(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return running && generation == gen }

    // MARK: Ag

    /// Etkin IPv4 arayuzleri (loopback haric, coklu yayin destekli).
    private static func interfaces() -> [in_addr] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [in_addr] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let f = Int32(p.pointee.ifa_flags)
            guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  f & IFF_UP != 0, f & IFF_LOOPBACK == 0, f & IFF_MULTICAST != 0 else { continue }
            let sin = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            out.append(sin.sin_addr)
        }
        return out
    }

    private static func join(_ s: Int32) {
        for ifc in interfaces() {
            var mreq = ip_mreq(imr_multiaddr: in_addr(s_addr: inet_addr(LsConst.group)), imr_interface: ifc)
            setsockopt(s, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))   // zaten uyeyse hata onemsiz
        }
    }

    private func announce(_ s: Int32, _ announce: Bool) {
        let data = [UInt8](LsJSON.encodeInfo(selfInfo(), announce: announce))
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = in_port_t(UInt16(LsConst.port).bigEndian)
        dest.sin_addr = in_addr(s_addr: inet_addr(LsConst.group))
        for var ifc in Self.interfaces() {
            lock.lock()
            if running, fd == s {
                setsockopt(s, IPPROTO_IP, IP_MULTICAST_IF, &ifc, socklen_t(MemoryLayout<in_addr>.size))
                _ = withUnsafePointer(to: &dest) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(s, data, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            lock.unlock()
        }
    }

    private func tickLoop(_ s: Int32, _ gen: Int) {
        var n = 0
        while isCurrent(gen) {
            Self.join(s)                       // ag degisimlerinde uyeligi yenile
            announce(s, true)
            // Ilk acilista hizli tekrar: ilk paket kacarsa liste bos kalmasin.
            var wait = n < 2 ? 2.0 : 10.0
            n += 1
            while wait > 0, isCurrent(gen) { Thread.sleep(forTimeInterval: 0.5); wait -= 0.5 }
        }
    }

    private func receiveLoop(_ s: Int32, _ gen: Int) {
        var buf = [UInt8](repeating: 0, count: 16 * 1024)
        let myFingerprint = selfInfo().fingerprint
        while isCurrent(gen) {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(s, &buf, buf.count, 0, $0, &len) }
            }
            guard n > 0 else { continue }       // zaman asimi (1 sn) ya da gecici hata
            guard let (info, ann) = try? LsJSON.decodeInfoText(Data(buf[0..<n])),
                  !LsFingerprint.same(info.fingerprint, myFingerprint) else { continue }
            var a = from.sin_addr
            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &a, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            onDevice(info, String(decoding: ipBuf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self), ann == true)
        }
        lock.lock()
        if fd == s { fd = -1 }
        lock.unlock()
        close(s)
    }

    /// /register basarisizsa: coklu yayin `announce:false` (buna yanit verilmez).
    func announceReply() {
        lock.lock(); let s = running ? fd : -1; lock.unlock()
        guard s >= 0 else { return }
        announce(s, false)
    }
}
