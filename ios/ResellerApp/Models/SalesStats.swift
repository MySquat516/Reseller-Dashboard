import Foundation

/// Verkäufe im Zeitraum mit Summen, kumuliertem Gewinn, besten und schwächsten Verkäufen und Gruppen.
///
/// Regeln wie `GET /api/sales` (`saleRow`) in `server.js` und die Auswertungen in `public/analysis.js` und
/// `public/sales.js`; eine Abweichung ist ein Fehler. Ein reiner Wert, „jetzt“ und Zeitzone kommen von außen.
struct SalesStats: Equatable {
    /// Eine Zeile pro Verkauf. Leere Texte sind "".
    struct Sale: Equatable, Identifiable {
        let id: UUID
        let title: String
        let brand: String
        let category: String
        let platform: String
        let purchasePrice: Double
        let soldPrice: Double
        /// Gebühren und Versand.
        let costs: Double
        let profit: Double
        /// `nil` bei Verkaufspreis 0.
        let margin: Double?
        /// Verkaufstag „JJJJ-MM-TT“ (ersatzweise der Anlegetag).
        let soldDate: String
        /// Tage von „Online seit“ bis „Verkauft am“, nur wenn beide gesetzt sind und das Ergebnis nicht negativ ist.
        let standtime: Int?
        let createdAt: String
    }

    struct Totals: Equatable {
        var count = 0
        var revenue = 0.0
        /// Einkaufspreise.
        var cost = 0.0
        /// Gebühren und Versand.
        var fees = 0.0
        var profit = 0.0
    }

    /// Gewinn je Verkaufstag und der bis dahin aufsummierte Gewinn, beide auf Cent gerundet.
    struct CumulativeDay: Equatable, Identifiable {
        let day: String
        let count: Int
        let profit: Double
        let total: Double
        var id: String { day }
    }

    enum Grouping: String, CaseIterable, Identifiable {
        case platform, category, brand

        var id: String { rawValue }

        var label: String {
            switch self {
            case .platform: return "Plattform"
            case .category: return "Kategorie"
            case .brand: return "Marke"
            }
        }
    }

    static let noValue = "Ohne Angabe"

    let period: StatsPeriod
    /// Erster Tag des Zeitraums, `nil` bei „Alles“.
    let from: String?
    /// Neueste zuerst.
    let sales: [Sale]
    let totals: Totals
    let cumulative: [CumulativeDay]
    let best: [Sale]
    let worst: [Sale]
    /// Plattformen der Verkäufe im Zeitraum, deutsch sortiert.
    let platforms: [String]

    init(items: [Item], period: StatsPeriod, now: Date = Date(), calendar: Calendar = .current) {
        let from = Day.periodStart(period, today: Day.string(now, calendar))
        self.period = period
        self.from = from

        // Neueste zuerst. Bei gleichem Tag nimmt der Server die höhere ID; lokal gibt es keine,
        // deshalb der spätere Anlegezeitpunkt und dann der Titel.
        let sales = items
            .filter(\.countsAsSale)
            .map(Self.sale)
            .filter { sale in from.map { sale.soldDate >= $0 } ?? true }
            .sorted { a, b in
                if a.soldDate != b.soldDate { return a.soldDate > b.soldDate }
                if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
                return a.title < b.title
            }
        self.sales = sales

        totals = Totals(
            count: sales.count,
            revenue: sales.reduce(0) { $0 + $1.soldPrice },
            cost: sales.reduce(0) { $0 + $1.purchasePrice },
            fees: sales.reduce(0) { $0 + $1.costs },
            profit: sales.reduce(0) { $0 + $1.profit }
        )

        // Wie `cumulativeSeries`: Summe über die ungerundeten Tageswerte, gerundet wird nur die Anzeige.
        var byDay: [String: (count: Int, profit: Double)] = [:]
        for sale in sales {
            byDay[sale.soldDate, default: (0, 0)].count += 1
            byDay[sale.soldDate, default: (0, 0)].profit += sale.profit
        }
        var running = 0.0
        cumulative = byDay.keys.sorted().map { day in
            let entry = byDay[day]!
            running += entry.profit
            return CumulativeDay(day: day, count: entry.count, profit: Self.cents(entry.profit), total: Self.cents(running))
        }

        // Wie `renderSales`: stabil nach Gewinn absteigend; die schwächsten von hinten, ohne die besten.
        let byProfit = sales.enumerated()
            .sorted { $0.element.profit != $1.element.profit ? $0.element.profit > $1.element.profit : $0.offset < $1.offset }
            .map(\.element)
        let best = Array(byProfit.prefix(5))
        let bestIDs = Set(best.map(\.id))
        self.best = best
        worst = Array(byProfit.reversed().filter { !bestIDs.contains($0.id) }.prefix(5))

        platforms = Set(sales.map(\.platform).filter { !$0.isEmpty }).sorted(by: Self.germanOrder)
    }

    /// Gewinn je Gruppe wie `groupRows`: nach Gewinn sortiert, bei Gleichstand nach Name; bei mehr als acht Gruppen
    /// die besten sieben einzeln und der Rest als „Weitere (N)“.
    func groups(by grouping: Grouping) -> [DashboardStats.Group] {
        var result: [String: DashboardStats.Group] = [:]
        for sale in sales {
            let value: String
            switch grouping {
            case .platform: value = sale.platform
            case .category: value = sale.category
            case .brand: value = sale.brand
            }
            let name = value.isEmpty ? Self.noValue : value
            result[name, default: DashboardStats.Group(name: name)].count += 1
            result[name, default: DashboardStats.Group(name: name)].revenue += sale.soldPrice
            result[name, default: DashboardStats.Group(name: name)].profit += sale.profit
        }
        var list = result.values.sorted {
            $0.profit != $1.profit ? $0.profit > $1.profit : Self.germanOrder($0.name, $1.name)
        }
        if list.count > 8 {
            let rest = list[7...]
            var others = DashboardStats.Group(name: "Weitere (\(rest.count))")
            for group in rest {
                others.count += group.count
                others.revenue += group.revenue
                others.profit += group.profit
            }
            list = Array(list.prefix(7)) + [others]
        }
        return list.map { group in
            var rounded = group
            rounded.revenue = Self.cents(group.revenue)
            rounded.profit = Self.cents(group.profit)
            return rounded
        }
    }

    // MARK: Regeln wie auf dem Server

    private static func sale(_ item: Item) -> Sale {
        let soldPrice = item.soldPrice ?? 0
        let profit = DashboardStats.profit(item)
        var standtime: Int?
        if let listed = DashboardStats.nonEmpty(item.listedDate), let sold = DashboardStats.nonEmpty(item.soldDate),
           let days = Day.diff(listed, sold), days >= 0 {
            standtime = days
        }
        return Sale(
            id: item.id, title: item.title, brand: item.brand ?? "", category: item.category ?? "",
            platform: item.platform ?? "", purchasePrice: item.purchasePrice ?? 0, soldPrice: soldPrice,
            costs: (item.fees ?? 0) + (item.shippingCost ?? 0), profit: profit,
            margin: soldPrice != 0 ? profit / soldPrice : nil,
            soldDate: DashboardStats.soldDay(item), standtime: standtime, createdAt: item.createdAt ?? ""
        )
    }

    /// Reihenfolge wie `localeCompare(…, 'de')` in der Webapp.
    static func germanOrder(_ a: String, _ b: String) -> Bool {
        a.compare(b, locale: Locale(identifier: "de_DE")) == .orderedAscending
    }

    /// Auf Cent gerundet wie `Math.round` in JavaScript (bei ,5 nach oben, auch bei negativen Werten).
    private static func cents(_ value: Double) -> Double {
        (value * 100 + 0.5).rounded(.down) / 100
    }
}
