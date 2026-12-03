import Foundation

/// Wo die App ihre Artikel speichert. Gespeichert unter `storageMode` in den UserDefaults.
enum StorageMode: String, CaseIterable, Identifiable {
    /// Nur auf diesem Gerät (Standard).
    case local
    /// Auf dem eigenen Reseller-Dashboard-Server.
    case server

    static let key = "storageMode"
    static let serverURLKey = "serverURL"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .local: return "Auf diesem Gerät"
        case .server: return "Mein Server"
        }
    }

    /// Liest den Modus und legt ihn beim ersten Start fest: Wer vor dem Update schon eine Serveradresse
    /// eingetragen hatte, bleibt beim Server, alle anderen starten lokal.
    @discardableResult
    static func resolve(in defaults: UserDefaults = .standard) -> StorageMode {
        if let raw = defaults.string(forKey: key), let mode = StorageMode(rawValue: raw) {
            return mode
        }
        let address = defaults.string(forKey: serverURLKey) ?? ""
        let mode: StorageMode = address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .local : .server
        defaults.set(mode.rawValue, forKey: key)
        return mode
    }

    /// Die App öffnet die Einstellungen nur, wenn sie auf den Server zeigt, aber keine Adresse hat.
    static func needsSetup(in defaults: UserDefaults = .standard) -> Bool {
        let address = defaults.string(forKey: serverURLKey) ?? ""
        return resolve(in: defaults) == .server && address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
