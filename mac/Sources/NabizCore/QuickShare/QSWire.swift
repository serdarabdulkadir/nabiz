import Foundation

// Quick Share: en kucuk protobuf (proto2) kodlayici / cozucu. Yalniz kullanilan tel turleri:
// 0 varint, 2 uzunluklu (bytes / string / alt mesaj); 1 ve 5 (sabit 64 / 32 bit) okunurken atlanir.
// Yeni bagimlilik (swift-protobuf + protoc) yerine elle yazildi; alan numaralari QuickShare/proto/*.proto
// dosyalarindan (Apache-2.0, google/nearby ve google/ukey2) birebir alinmistir. Belirtim: docs/protokol.md bolum 20.

public enum QSWireError: Error, Equatable {
    case truncated
    case badVarint
    case badWireType(Int)
}

/// Bir mesaji alan alan yazar (alan numarasi sirasi cagirana aittir).
public struct QSWriter {
    public private(set) var data = Data()
    public init() {}

    public mutating func varint(_ v: UInt64) {
        var v = v
        while v >= 0x80 {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }

    private mutating func tag(_ field: Int, _ wire: Int) { varint(UInt64(field << 3 | wire)) }

    /// int32 / int64 / enum / bool: negatifler proto kurali geregi 10 bayt (ikiye tumleyen 64 bit).
    public mutating func int(_ field: Int, _ v: Int64) {
        tag(field, 0)
        varint(UInt64(bitPattern: v))
    }

    public mutating func uint(_ field: Int, _ v: UInt64) {
        tag(field, 0)
        varint(v)
    }

    public mutating func bool(_ field: Int, _ v: Bool) { int(field, v ? 1 : 0) }

    public mutating func bytes(_ field: Int, _ v: Data) {
        tag(field, 2)
        varint(UInt64(v.count))
        data.append(v)
    }

    public mutating func string(_ field: Int, _ v: String) { bytes(field, Data(v.utf8)) }
}

/// Okunan tek alan.
public struct QSField {
    public let number: Int
    public let wire: Int
    public let varint: UInt64
    public let bytes: Data

    public var int64: Int64 { Int64(bitPattern: varint) }
    /// int32 alanlari 64 bit varint olarak gelir; alt 32 bit isaretli okunur.
    public var int32: Int32 { Int32(truncatingIfNeeded: Int64(bitPattern: varint)) }
    public var int: Int { Int(truncatingIfNeeded: Int64(bitPattern: varint)) }
    public var bool: Bool { varint != 0 }
    public var string: String { String(decoding: bytes, as: UTF8.self) }
}

public enum QSReader {
    /// Mesajin tum alanlari, geldikleri sirayla. Bilinmeyen alanlar da doner (cagiran yok sayar).
    public static func fields(_ data: Data) throws -> [QSField] {
        let b = [UInt8](data)
        var i = 0
        var out: [QSField] = []
        func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard i < b.count else { throw QSWireError.truncated }
                let byte = b[i]; i += 1
                guard shift < 64 else { throw QSWireError.badVarint }
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
        }
        while i < b.count {
            let key = try readVarint()
            let number = Int(key >> 3)
            let wire = Int(key & 7)
            switch wire {
            case 0:
                out.append(QSField(number: number, wire: 0, varint: try readVarint(), bytes: Data()))
            case 1:
                guard i + 8 <= b.count else { throw QSWireError.truncated }
                i += 8
            case 2:
                let n = try readVarint()
                guard n <= UInt64(b.count - i) else { throw QSWireError.truncated }
                let len = Int(n)
                out.append(QSField(number: number, wire: 2, varint: 0, bytes: Data(b[i..<(i + len)])))
                i += len
            case 5:
                guard i + 4 <= b.count else { throw QSWireError.truncated }
                i += 4
            default:
                throw QSWireError.badWireType(wire)
            }
        }
        return out
    }
}

extension Array where Element == QSField {
    /// Alanin son degeri (proto2 tekil alan kurali: sonuncu kazanir).
    func last(_ n: Int) -> QSField? { last { $0.number == n } }
    func all(_ n: Int) -> [QSField] { filter { $0.number == n } }
}
