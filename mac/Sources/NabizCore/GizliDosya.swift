// Gizli dosya yazimi (anahtarlar, pin): dizin 0700, dosya 0600. Gecici dosya O_CREAT|O_EXCL ile bastan 0600
// acilir (genis izinle hic var olmaz, sembolik bag izlenmez), icerik yazilir, sonra atomik rename ile yerine gecer.
import Foundation

public enum GizliDosyaHata: Error, Equatable { case acilamadi(String), yazilamadi(String), tasinamadi(String) }

public enum GizliDosya {
    /// Dizini olusturur ve izinlerini her cagrida 0700'e zorlar.
    public static func dizinHazirla(_ dizin: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dizin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard chmod(dizin.path, 0o700) == 0 else { throw GizliDosyaHata.yazilamadi(dizin.lastPathComponent) }
    }

    /// Yedekten (Time Machine / iCloud) dislar; hata onemsizdir.
    public static func yedektenDisla(_ url: URL) {
        var u = url
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }

    /// Acilista dosya izni 0600, dizin 0700 ve yedek disi olarak dogrulanir / duzeltilir.
    public static func izinleriDuzelt(dosya: URL) {
        let dizin = dosya.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: dizin.path) { try? dizinHazirla(dizin); yedektenDisla(dizin) }
        if FileManager.default.fileExists(atPath: dosya.path) { chmod(dosya.path, 0o600); yedektenDisla(dosya) }
    }

    /// Yeni dosyayi 0600 olusturur (`O_CREAT|O_EXCL|O_NOFOLLOW`); ayni adda kalinti varsa once silinir.
    public static func olustur(_ veri: Data, at url: URL) throws {
        unlink(url.path)
        let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw GizliDosyaHata.acilamadi(url.lastPathComponent) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            guard fchmod(fd, 0o600) == 0 else { throw GizliDosyaHata.yazilamadi(url.lastPathComponent) }
            try handle.write(contentsOf: veri)
            try handle.synchronize()
            try handle.close()
        } catch {
            unlink(url.path)
            throw (error as? GizliDosyaHata) ?? GizliDosyaHata.yazilamadi(url.lastPathComponent)
        }
    }

    /// Atomik yazim: dizin 0700, gecici dosya 0600 (O_EXCL), sonra rename.
    public static func yaz(_ veri: Data, to url: URL) throws {
        let dizin = url.deletingLastPathComponent()
        try dizinHazirla(dizin)
        let gecici = dizin.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).yeni")
        try olustur(veri, at: gecici)
        guard rename(gecici.path, url.path) == 0 else {
            unlink(gecici.path)
            throw GizliDosyaHata.tasinamadi(url.lastPathComponent)
        }
        yedektenDisla(dizin); yedektenDisla(url)
    }
}
