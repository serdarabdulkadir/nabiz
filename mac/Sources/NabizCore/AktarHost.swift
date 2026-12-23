import Foundation
import Network

/// IPv6 kapsam kimligi ve IPv4-eslemeli onek atilir; iki baglantinin ayni cihazdan geldigini karsilastirmak icin.
public func aktarNormalizeHost(_ s: String) -> String {
    var h = s
    if let i = h.firstIndex(of: "%") { h = String(h[..<i]) }
    if h.lowercased().hasPrefix("::ffff:") { h.removeFirst(7) }
    return h.lowercased()
}

public func aktarHost(of endpoint: NWEndpoint) -> String? {
    guard case .hostPort(let host, _) = endpoint else { return nil }
    return aktarNormalizeHost("\(host)")
}
