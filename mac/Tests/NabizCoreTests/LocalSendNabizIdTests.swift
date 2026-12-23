import Testing
import Foundation
@testable import NabizCore

// nabizId: LocalSend bilgisine ek alan ve aktif Nabiz oturumundaki esin LocalSend girdisini gizleme (bolum 15).

private func dev(_ fp: String, _ alias: String, _ ip: String, _ nid: String? = nil) -> LsDevice {
    LsDevice(info: LsInfo(alias: alias, fingerprint: fp, nabizId: nid), ip: ip, lastSeen: Date())
}

@Suite("LocalSend: nabizId") struct LocalSendNabizIdTests {
    @Test func kodlaCoz() throws {
        let i = LsInfo(alias: "Mac", fingerprint: "fp1", nabizId: "dev-1")
        let back = try LsJSON.decodeInfoText(LsJSON.encodeInfo(i, announce: true)).info
        #expect(back.nabizId == "dev-1")
        #expect(try LsJSON.decodeInfoText(LsJSON.encodeInfo(LsInfo(alias: "Mac", fingerprint: "fp1"))).info.nabizId == nil)
    }

    @Test func nabizIdIleGizler() {
        let all = [dev("a", "Tel", "10.0.0.5", "tel-1"), dev("b", "Baska", "10.0.0.6", "x"), dev("c", "Resmi", "10.0.0.7")]
        let r = LsVisible.filter(all, peer: LsPeer(id: "tel-1", ip: "10.0.0.5", alias: "Tel"))
        #expect(r.map(\.id) == ["b", "c"])
    }

    @Test func oturumYoksaHepsiGorunur() {
        let all = [dev("a", "Tel", "10.0.0.5", "tel-1")]
        #expect(LsVisible.filter(all, peer: nil).count == 1)
    }

    @Test func nabizIdYoksaIpVeAdIleGizler() {
        let all = [dev("a", "Tel", "10.0.0.5"), dev("b", "Tel", "10.0.0.9"), dev("c", "Diger", "10.0.0.5")]
        let r = LsVisible.filter(all, peer: LsPeer(id: "tel-1", ip: "10.0.0.5", alias: "Tel"))
        #expect(r.map(\.id) == ["b", "c"])
    }
}
