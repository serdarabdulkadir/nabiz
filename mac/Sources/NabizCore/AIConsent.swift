import Foundation

/// AI saglayicilarinin yerel oturum kaydini (kimlik dosyasi / Anahtar Zinciri / veritabani) okuma izni.
/// Kullanici arac basina acikca "Izin ver" demeden hicbir kimlik kaynagi OKUNMAZ; varlik tespiti yalniz dosya var mi bakar.
public enum AIConsent {
    public static func key(_ id: AIProviderID) -> String { "ai.consent.\(id.rawValue)" }
    static let migratedKey = "ai.consent.migrated"

    public static func granted(_ id: AIProviderID, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key(id))
    }

    public static func grant(_ id: AIProviderID, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key(id))
    }

    public static func revoke(_ id: AIProviderID, defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: key(id))
    }

    /// Eski surumde kullanicinin kendi actigi saglayicilar (kayitli ayar) calismaya devam eder; bir kez calisir.
    public static func migrate(savedEnabled: [String]?, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)
        for raw in savedEnabled ?? [] {
            if let id = AIProviderID(rawValue: raw) { grant(id, defaults: defaults) }
        }
    }

    /// Izin penceresinde gosterilen kisa aciklama: ne okunur, nereye gider.
    public static func explanation(_ id: AIProviderID) -> String {
        switch id {
        case .claude:
            String(localized: "Nabız, Claude Code'un oturum kaydını (Anahtar Zinciri ya da ~/.claude) okur ve yalnız api.anthropic.com'a gönderir.")
        case .codex:
            String(localized: "Nabız, ~/.codex/auth.json içindeki Codex oturumunu okur ve yalnız chatgpt.com'a gönderir.")
        case .cursor:
            String(localized: "Nabız, Cursor'un yerel veritabanındaki (state.vscdb) oturumu okur ve yalnız cursor.com'a gönderir.")
        }
    }
}
