import Foundation
import Security
import Darwin

// LocalSend TLS kimligi: cihaz basina kalici, kendinden imzali EC P-256 sertifika (10 yil). /usr/bin/openssl ile uretilir,
// PKCS#12 yalniz BELLEGE ice aktarilir (anahtarliga hicbir sey yazilmaz). Parmak izi = sertifika DER SHA-256, buyuk harf hex.
// Dizin 0700, dosyalar 0600; parola argv'ye yazilmaz (`file:`). Protokol: docs/protokol.md bolum 15.

public struct LsIdentity: @unchecked Sendable {   // SecIdentity degismez bir CF nesnesidir
    public let identity: SecIdentity
    public let certificateDER: Data
    public let fingerprint: String

    init(identity: SecIdentity, certificateDER: Data) {
        self.identity = identity
        self.certificateDER = certificateDER
        fingerprint = LsFingerprint.certificate(der: certificateDER)
    }
}

public enum LsIdentityError: Error, Equatable, Sendable {
    case openssl(String)
    case yazilamadi(String)
    case iceAktarilamadi(Int32)
}

public enum LsIdentityStore {
    public static let opensslPath = "/usr/bin/openssl"
    static let keyName = "anahtar.pem"
    static let certName = "sertifika.pem"
    static let p12Name = "kimlik.p12"
    static let passName = "parola.txt"
    static let configName = "openssl.cnf"
    private static let lock = NSLock()

    /// `~/Library/Application Support/Nabiz/localsend`
    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Nabiz/localsend", isDirectory: true)
    }

    /// Ana is parcacigini bloklamadan `loadOrCreate`. Basarisizsa nil (cagiran http'ye duser).
    public static func loadOrCreateAsync(directory: URL, openssl: String = opensslPath) async -> LsIdentity? {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .utility).async {
                c.resume(returning: try? loadOrCreate(directory: directory, openssl: openssl))
            }
        }
    }

    /// Kayitli kimlik okunabiliyorsa aynen dondurur (parmak izi sabit); yoksa / bozuksa yeniden uretir. Bloklar.
    public static func loadOrCreate(directory: URL, openssl: String = opensslPath) throws -> LsIdentity {
        lock.lock(); defer { lock.unlock() }
        try prepare(directory)
        if let existing = try? load(directory: directory) { return existing }
        try generate(directory: directory, openssl: openssl)
        return try load(directory: directory)
    }

    static func load(directory: URL) throws -> LsIdentity {
        let p12 = try Data(contentsOf: directory.appendingPathComponent(p12Name))
        let pass = try String(contentsOf: directory.appendingPathComponent(passName), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // `kSecImportToMemoryOnly` olmadan macOS kimligi varsayilan anahtarliga yazar.
        var options: [String: Any] = [kSecImportExportPassphrase as String: pass]
        // macOS 14'te bu anahtar yok; orada kimlik anahtarlikta kalir (LocalSend TLS kimligi, dusuk etki).
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let raw = first[kSecImportItemIdentity as String],
              CFGetTypeID(raw as CFTypeRef) == SecIdentityGetTypeID() else {
            throw LsIdentityError.iceAktarilamadi(status)
        }
        let identity = raw as! SecIdentity   // tur yukarida dogrulandi
        var certificate: SecCertificate?
        let cs = SecIdentityCopyCertificate(identity, &certificate)
        guard cs == errSecSuccess, let certificate else { throw LsIdentityError.iceAktarilamadi(cs) }
        for name in [keyName, certName, p12Name, passName] {
            chmod(directory.appendingPathComponent(name).path, 0o600)
        }
        return LsIdentity(identity: identity, certificateDER: SecCertificateCopyData(certificate) as Data)
    }

    private static func prepare(_ directory: URL) throws {
        try GizliDosya.dizinHazirla(directory)
    }

    /// Her sey once `.yeni` adli gecici dosyalara (0600) yazilir, sonra atomik `rename` ile eskilerin uzerine tasinir.
    private static func generate(directory: URL, openssl: String) throws {
        func temp(_ name: String) -> URL { directory.appendingPathComponent(name + ".yeni") }
        let key = temp(keyName), cert = temp(certName), p12 = temp(p12Name), pass = temp(passName), config = temp(configName)
        // openssl var olan dosyanin uzerine yazarken izinleri korur: dosyalar bastan 0600 acilir.
        for url in [key, cert, p12] { try writePrivate(Data(), to: url) }
        let password = AktarHex.string((0..<32).map { _ in UInt8.random(in: 0...255) })
        try writePrivate(Data((password + "\n").utf8), to: pass)
        let cnf = """
        [req]
        distinguished_name = dn
        prompt = no
        x509_extensions = ext
        [dn]
        CN = Nabiz
        [ext]
        basicConstraints = critical,CA:false
        keyUsage = critical,digitalSignature
        extendedKeyUsage = serverAuth,clientAuth

        """
        try writePrivate(Data(cnf.utf8), to: config)
        try run(openssl, ["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-param_enc", "named_curve", "-out", key.path])
        try run(openssl, ["req", "-new", "-x509", "-sha256", "-days", "3650", "-config", config.path,
                          "-key", key.path, "-out", cert.path])
        try run(openssl, ["pkcs12", "-export", "-inkey", key.path, "-in", cert.path, "-name", "Nabiz",
                          "-out", p12.path, "-passout", "file:" + pass.path])
        for (from, name) in [(key, keyName), (cert, certName), (config, configName), (pass, passName), (p12, p12Name)] {
            let to = directory.appendingPathComponent(name)
            guard chmod(from.path, 0o600) == 0, rename(from.path, to.path) == 0 else {
                throw LsIdentityError.yazilamadi(name)
            }
        }
    }

    /// PeerStore ile ayni yol: kalinti silinir, O_CREAT|O_EXCL|O_NOFOLLOW 0600 (NabizCore GizliDosya).
    private static func writePrivate(_ data: Data, to url: URL) throws {
        do { try GizliDosya.olustur(data, at: url) } catch { throw LsIdentityError.yazilamadi(url.lastPathComponent) }
    }

    private static func run(_ openssl: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: openssl)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { throw LsIdentityError.openssl("calistirilamadi") }
        if done.wait(timeout: .now() + 30) == .timedOut {
            process.terminate()
            throw LsIdentityError.openssl("zaman asimi")
        }
        guard process.terminationStatus == 0 else {
            throw LsIdentityError.openssl("\(arguments.first ?? "") cikis \(process.terminationStatus)")
        }
    }
}
