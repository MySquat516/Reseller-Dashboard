import Foundation

/// Suche, Plattform-Filter und Sortierung der Verkäufe-Liste, wie die Tabelle in `public/sales.js`.
struct SalesQuery: Equatable {
    enum SortKey: String, CaseIterable, Identifiable {
        case soldDate, title, platform, purchasePrice, soldPrice, costs, profit, margin, standtime

        var id: String { rawValue }

        var label: String {
            switch self {
            case .soldDate: return "Datum"
            case .title: return "Titel"
            case .platform: return "Plattform"
            case .purchasePrice: return "Einkauf"
            case .soldPrice: return "Verkauf"
            case .costs: return "Kosten"
            case .profit: return "Gewinn"
            case .margin: return "Marge"
            case .standtime: return "Tage"
            }
        }

        /// Text beginnt bei A, Zahlen und Daten mit dem größten bzw. neuesten Wert.
        var startsAscending: Bool { self == .title || self == .platform }
    }

    /// Sucht in Titel, Marke, Kategorie und Plattform.
    var search = ""
    /// `nil` = alle Plattformen.
    var platform: String?
    var sortKey: SortKey = .soldDate
    var ascending = false

    /// Dieselbe Spalte dreht die Richtung um, eine neue beginnt mit ihrer Standardrichtung.
    mutating func sort(by key: SortKey) {
        if key == sortKey {
            ascending.toggle()
        } else {
            sortKey = key
            ascending = key.startsAscending
        }
    }

    /// Kommt die gewählte Plattform im Zeitraum nicht mehr vor, gilt wieder „Alle“.
    mutating func dropUnknownPlatform(_ platforms: [String]) {
        if let platform, !platforms.contains(platform) { self.platform = nil }
    }

    func apply(_ sales: [SalesStats.Sale]) -> [SalesStats.Sale] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rows = sales.filter { sale in
            (platform == nil || sale.platform == platform)
                && (text.isEmpty || [sale.title, sale.brand, sale.category, sale.platform]
                    .contains { $0.lowercased().contains(text) })
        }
        // Stabil: bei gleichem Wert bleibt die Reihenfolge der Liste, in beiden Richtungen.
        return rows.enumerated()
            .sorted { a, b in
                let order = compare(a.element, b.element)
                if order != .orderedSame { return ascending ? order == .orderedAscending : order == .orderedDescending }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// Sortierwerte wie `SALES_COLS[].v`: Text kleingeschrieben, fehlende Marge ganz unten, fehlende Standzeit −1.
    private func compare(_ a: SalesStats.Sale, _ b: SalesStats.Sale) -> ComparisonResult {
        switch sortKey {
        case .soldDate: return Self.order(a.soldDate, b.soldDate)
        case .title: return Self.order(a.title.lowercased(), b.title.lowercased())
        case .platform: return Self.order(a.platform.lowercased(), b.platform.lowercased())
        case .purchasePrice: return Self.order(a.purchasePrice, b.purchasePrice)
        case .soldPrice: return Self.order(a.soldPrice, b.soldPrice)
        case .costs: return Self.order(a.costs, b.costs)
        case .profit: return Self.order(a.profit, b.profit)
        case .margin: return Self.order(a.margin ?? -.infinity, b.margin ?? -.infinity)
        case .standtime: return Self.order(a.standtime ?? -1, b.standtime ?? -1)
        }
    }

    private static func order<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }
}

/// Summenzeile unter der Liste, für die gerade angezeigten Verkäufe.
struct SalesSummary: Equatable {
    let count: Int
    let purchase: Double
    let revenue: Double
    let costs: Double
    let profit: Double
    /// Gewinn / Umsatz, `nil` bei Umsatz 0.
    let margin: Double?
    /// Ø Standzeit der Verkäufe, die eine haben.
    let avgStandtime: Double?

    init(_ sales: [SalesStats.Sale]) {
        count = sales.count
        purchase = sales.reduce(0) { $0 + $1.purchasePrice }
        revenue = sales.reduce(0) { $0 + $1.soldPrice }
        costs = sales.reduce(0) { $0 + $1.costs }
        profit = sales.reduce(0) { $0 + $1.profit }
        margin = revenue != 0 ? profit / revenue : nil
        let days = sales.compactMap(\.standtime)
        avgStandtime = days.isEmpty ? nil : Double(days.reduce(0, +)) / Double(days.count)
    }
}
