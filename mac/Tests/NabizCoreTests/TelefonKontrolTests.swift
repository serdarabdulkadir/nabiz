import Testing
import Foundation
@testable import NabizCore

private func roundTrip(_ json: String) throws -> (PeerEnvelope, Bool) {
    let data = Data(json.utf8)
    let env = try PeerCodec.decode(data)
    let again = try PeerCodec.encode(env)
    let a = try JSONSerialization.jsonObject(with: data) as! NSObject
    let b = try JSONSerialization.jsonObject(with: again) as! NSObject
    return (env, a == b)
}

@Test func telCmdKodlaCoz() throws {
    let (env, same) = try roundTrip(#"{"t":"tel.cmd","id":40,"eylem":"kilitle"}"#)
    #expect(env.message == .telCmd(.kilitle) && env.id == 40 && same)
    for e in TelEylem.allCases {
        let d = try PeerCodec.encode(PeerEnvelope(.telCmd(e)))
        #expect(try PeerCodec.decode(d).message == .telCmd(e))
    }
}

@Test func telCmdResultTumSonuclar() throws {
    for s in [TelSonuc.tamam, .izin_yok, .kapali, .hata] {
        let d = try PeerCodec.encode(PeerEnvelope(.telCmdResult(eylem: .kilitle, sonuc: s), id: 3))
        let env = try PeerCodec.decode(d)
        #expect(env.message == .telCmdResult(eylem: .kilitle, sonuc: s) && env.id == 3)
    }
    let (env, same) = try roundTrip(#"{"t":"tel.cmd.result","id":41,"eylem":"kilitle","sonuc":"izin_yok"}"#)
    #expect(env.message == .telCmdResult(eylem: .kilitle, sonuc: .izin_yok) && same)
}

@Test func telStateKodlaCoz() throws {
    let (env, same) = try roundTrip(#"{"t":"tel.state","kilitli":true,"ekranAcik":false,"zilModu":"titresim"}"#)
    #expect(env.message == .telState(TelState(kilitli: true, ekranAcik: false, zilModu: .titresim)) && same)
}

@Test func zilModuEylemEslemesi() {
    #expect(TelEylem.sessiz.zilModu == .sessiz && TelEylem.titresim.zilModu == .titresim && TelEylem.sesli.zilModu == .sesli)
    #expect(TelEylem.kilitle.zilModu == nil && TelEylem.uyandir.zilModu == nil)
    for m in TelZilModu.allCases { #expect(m.eylem.zilModu == m) }
}

@Test func sensorluVeSensorsuzStats() throws {
    let (env, same) = try roundTrip(#"{"t":"stats","snap":{"ts":1795000010,"sensor":{"sicaklik":71.5,"fanRpm":[2100],"gucW":8.4}}}"#)
    guard case .stats(let s) = env.message else { Issue.record("stats degil"); return }
    #expect(same && s.sensor?.sicaklik == 71.5 && s.sensor?.fanRpm == [2100] && s.sensor?.gucW == 8.4)
    let (env2, same2) = try roundTrip(#"{"t":"stats","snap":{"ts":1795000011,"gpu":12}}"#)
    guard case .stats(let s2) = env2.message else { Issue.record("stats degil"); return }
    #expect(same2 && s2.sensor == nil)
}
