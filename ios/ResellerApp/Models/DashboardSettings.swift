import Foundation

/// Zeitraum für Kennzahlen und Diagramme, wie in der Webapp (`period` bei `/api/stats`).
enum StatsPeriod: String, CaseIterable, Identifiable, Codable, Sendable {
    case month
    case threeMonths = "3m"
    case year
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .month: return "Dieser Monat"
        case .threeMonths: return "3 Monate"
        case .year: return "Dieses Jahr"
        case .all: return "Alles"
        }
    }

    /// Kurzform für die Zeitraum-Wahl im Dashboard.
    var shortLabel: String {
        switch self {
        case .month: return "Monat"
        case .threeMonths: return "3 Mon."
        case .year: return "Jahr"
        case .all: return "Alles"
        }
    }
}

/// Einstellungen fürs Dashboard. Mit Server dieselben wie in der Webapp (`GET`/`PUT /api/settings`),
/// lokal auf dem Gerät gespeichert. Gleiche Regeln wie `cleanSettings` in `server.js`.
struct DashboardSettings: Codable, Equatable, Sendable {
    static let deadDaysRange = 7...365
    static let maxGoal = 10_000_000.0

    var defaultPeriod: StatsPeriod = .all
    /// Ab wie vielen Tagen ein unverkaufter Artikel als Ladenhüter gilt.
    var deadDays = 60
    /// Gewinnziel pro Monat in Euro, `nil` = aus.
    var monthlyGoal: Double?

    init(defaultPeriod: StatsPeriod = .all, deadDays: Int = 60, monthlyGoal: Double? = nil) {
        self.defaultPeriod = defaultPeriod
        self.deadDays = deadDays
        self.monthlyGoal = monthlyGoal
    }

    private enum CodingKeys: String, CodingKey {
        case defaultPeriod = "default_period"
        case deadDays = "dead_days"
        case monthlyGoal = "monthly_goal"
    }

    /// Unbekannte oder ungültige Werte (z. B. von einer neueren Server-Version) fallen einzeln auf den Standard zurück.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DashboardSettings()
        defaultPeriod = (try? c.decode(StatsPeriod.self, forKey: .defaultPeriod)) ?? defaults.defaultPeriod
        let days = try? c.decode(Int.self, forKey: .deadDays)
        deadDays = days.flatMap { Self.deadDaysRange.contains($0) ? $0 : nil } ?? defaults.deadDays
        let goal = try? c.decodeIfPresent(Double.self, forKey: .monthlyGoal)
        monthlyGoal = goal.flatMap { $0 > 0 && $0 <= Self.maxGoal ? $0 : nil }
    }

    enum ValidationError: LocalizedError, Equatable {
        case deadDays
        case goal

        // Wortlaut wie bei `cleanSettings` in `server.js`.
        var errorDescription: String? {
            switch self {
            case .deadDays: return "Ladenhüter-Grenze: ganze Zahl von 7 bis 365 Tagen"
            case .goal: return "Monatsziel: Betrag über 0 € oder leer lassen"
            }
        }
    }

    /// Prüft wie der Server und rundet das Monatsziel auf Cent.
    func validated() throws -> DashboardSettings {
        guard Self.deadDaysRange.contains(deadDays) else { throw ValidationError.deadDays }
        var result = self
        if let goal = monthlyGoal {
            guard goal.isFinite, goal > 0, goal <= Self.maxGoal else { throw ValidationError.goal }
            result.monthlyGoal = (goal * 100).rounded() / 100
        }
        return result
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(defaultPeriod, forKey: .defaultPeriod)
        try c.encode(deadDays, forKey: .deadDays)
        // null schaltet das Ziel aus (auch auf dem Server), deshalb immer mitsenden.
        try c.encode(monthlyGoal, forKey: .monthlyGoal)
    }
}
