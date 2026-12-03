import Foundation

/// Kennzahlen fürs Dashboard, berechnet aus den Artikeln. In beiden Speicherorten derselbe Rechenweg.
///
/// Die Regeln sind dieselben wie bei `GET /api/stats` in `server.js`; eine Abweichung ist ein Fehler. Ein reiner Wert
/// ohne Server oder Datenbank, „jetzt“ und die Zeitzone kommen von außen (in Tests fest).
struct DashboardStats: Equatable {
    struct Totals: Equatable {
        var items = 0
        var sold = 0
        var unsold = 0
        var revenue = 0.0
        var cost = 0.0
        /// Gebühren und Versandkosten.
        var fees = 0.0
        var profit = 0.0
        var margin = 0.0
        var roi = 0.0
        var avgProfit = 0.0
        /// Einkaufswert der unverkauften Artikel (immer aktueller Stand).
        var stockValue = 0.0
        /// Verkauft, aber noch nicht bezahlt (über alle Zeiträume).
        var openPayments = 0.0
        var avgStandtime: Double?
        /// Ø Verkaufspreis minus Einstellpreis (nur Verkäufe mit Einstellpreis).
        var avgPriceDiff: Double?
        var winners = 0
        var losers = 0
        var hitRate: Double?
        var avgWin: Double?
        var avgLoss: Double?
        var profitPerStandDay: Double?
        var avgSalePrice: Double?
        /// Gewinn, wenn alle unverkauften Artikel mit Einstellpreis zu diesem Preis verkauft werden.
        var openExpectedProfit = 0.0
        var openPricedCount = 0
        var openUnpricedCount = 0
    }

    struct Sums: Equatable {
        var count = 0
        var revenue = 0.0
        var profit = 0.0
    }

    /// Der laufende Monat im Vergleich zum Vormonat (fair: nur bis zum gleichen Tag).
    struct ThisMonth: Equatable {
        let month: String
        let sums: Sums
        let previousMonth: String
        /// Letzter Tag des Vormonats, der mitzählt (heutiger Tag, höchstens der letzte Tag des Vormonats).
        let cutoffDay: Int
        let previousFull: Sums
        let previousToDate: Sums
    }

    struct Month: Equatable, Identifiable {
        /// „JJJJ-MM“
        let month: String
        var count = 0
        var revenue = 0.0
        var cost = 0.0
        var fees = 0.0
        var profit = 0.0
        var id: String { month }
    }

    struct Group: Equatable, Identifiable {
        let name: String
        var count = 0
        var revenue = 0.0
        var profit = 0.0
        var margin: Double { revenue != 0 ? profit / revenue : 0 }
        var id: String { name }
    }

    struct StatusCount: Equatable, Identifiable {
        let status: ItemStatus
        let count: Int
        var id: String { status.rawValue }
    }

    struct DeadItem: Equatable, Identifiable {
        let id: UUID
        let title: String
        let status: ItemStatus
        let purchasePrice: Double
        let days: Int
    }

    let period: StatsPeriod
    /// Erster Tag des Zeitraums („JJJJ-MM-TT“), `nil` bei „Alles“.
    let from: String?
    let deadDays: Int
    let totals: Totals
    let thisMonth: ThisMonth
    let monthly: [Month]
    let byCategory: [Group]
    let byBrand: [Group]
    let byPlatform: [Group]
    let byPayment: [Group]
    let byStatus: [StatusCount]
    /// Die 10 ältesten Ladenhüter.
    let deadStock: [DeadItem]
    let deadTotal: Int
    let deadCapital: Double

    static let groupPlaceholder = "—"

    init(items: [Item], period: StatsPeriod, deadDays: Int, now: Date = Date(), calendar: Calendar = .current) {
        let today = Day.string(now, calendar)
        let currentMonth = String(today.prefix(7))
        let from = Day.periodStart(period, today: today)
        self.period = period
        self.from = from
        self.deadDays = deadDays

        let soldAll = items.filter(\.countsAsSale)
        let sold = from.map { start in soldAll.filter { Self.soldDay($0) >= start } } ?? soldAll
        let unsold = items.filter { [.lager, .online, .reserviert].contains($0.status) }

        // Summen und Zusatzkennzahlen für den Zeitraum
        var t = Totals()
        t.items = items.count
        t.sold = sold.count
        t.unsold = unsold.count
        t.revenue = sold.reduce(0) { $0 + ($1.soldPrice ?? 0) }
        t.cost = sold.reduce(0) { $0 + ($1.purchasePrice ?? 0) }
        t.fees = sold.reduce(0) { $0 + ($1.fees ?? 0) + ($1.shippingCost ?? 0) }
        t.profit = t.revenue - t.cost - t.fees
        t.margin = t.revenue != 0 ? t.profit / t.revenue : 0
        t.roi = t.cost != 0 ? t.profit / t.cost : 0
        t.avgProfit = sold.isEmpty ? 0 : t.profit / Double(sold.count)
        t.stockValue = unsold.reduce(0) { $0 + ($1.purchasePrice ?? 0) }
        t.openPayments = soldAll.filter { $0.paymentStatus != "bezahlt" }.reduce(0) { $0 + ($1.soldPrice ?? 0) }

        let profits = sold.map(Self.profit)
        let standtimes: [Int?] = sold.map { item in
            guard let listed = Self.nonEmpty(item.listedDate), let soldDate = Self.nonEmpty(item.soldDate),
                  let days = Day.diff(listed, soldDate), days >= 0 else { return nil }
            return days
        }
        t.avgStandtime = Self.mean(standtimes.compactMap { $0.map(Double.init) })
        // Wie in JavaScript: ein Einstellpreis von 0 zählt hier nicht.
        t.avgPriceDiff = Self.mean(sold.compactMap { item in
            guard let listing = item.listingPrice, listing != 0 else { return nil }
            return (item.soldPrice ?? 0) - listing
        })
        let wins = profits.filter { $0 > 0 }
        let losses = profits.filter { $0 < 0 }
        t.winners = wins.count
        t.losers = losses.count
        t.hitRate = sold.isEmpty ? nil : Double(wins.count) / Double(sold.count)
        t.avgWin = Self.mean(wins)
        t.avgLoss = Self.mean(losses)
        let timed = zip(profits, standtimes).compactMap { profit, days in days.map { (profit, max($0, 1)) } }
        let timedDays = timed.reduce(0) { $0 + $1.1 }
        t.profitPerStandDay = timedDays > 0 ? timed.reduce(0) { $0 + $1.0 } / Double(timedDays) : nil
        t.avgSalePrice = sold.isEmpty ? nil : t.revenue / Double(sold.count)
        let priced = unsold.filter { $0.listingPrice != nil }
        t.openExpectedProfit = priced.reduce(0) { $0 + ($1.listingPrice ?? 0) - ($1.purchasePrice ?? 0) }
        t.openPricedCount = priced.count
        t.openUnpricedCount = unsold.count - priced.count
        totals = t

        // Monatsliste im Zeitraum, Monate ohne Verkäufe mit 0 aufgefüllt
        var byMonth: [String: Month] = [:]
        for item in sold {
            let key = String(Self.soldDay(item).prefix(7))
            guard Day.isMonthKey(key) else { continue }
            var month = byMonth[key] ?? Month(month: key)
            month.count += 1
            month.revenue += item.soldPrice ?? 0
            month.cost += item.purchasePrice ?? 0
            month.fees += (item.fees ?? 0) + (item.shippingCost ?? 0)
            month.profit += Self.profit(item)
            byMonth[key] = month
        }
        let keys = byMonth.keys.sorted()
        let startKey = from.map { String($0.prefix(7)) } ?? keys.first ?? currentMonth
        let endKey = keys.last.map { $0 > currentMonth ? $0 : currentMonth } ?? currentMonth
        if Day.monthSpan(startKey, endKey) <= 240 {
            monthly = Day.monthRange(startKey, endKey).map { byMonth[$0] ?? Month(month: $0) }
        } else {
            monthly = keys.compactMap { byMonth[$0] }
        }

        // Dieser Monat gegen den Vormonat bis zum gleichen Tag
        let previousMonth = Day.shiftMonth(currentMonth, by: -1)
        let cutoffDay = min(Int(today.suffix(2)) ?? 1, Day.daysInMonth(previousMonth))
        let inMonth = { (key: String) in soldAll.filter { Self.soldDay($0).hasPrefix(key) } }
        let previousAll = inMonth(previousMonth)
        thisMonth = ThisMonth(
            month: currentMonth,
            sums: Self.sums(inMonth(currentMonth)),
            previousMonth: previousMonth,
            cutoffDay: cutoffDay,
            previousFull: Self.sums(previousAll),
            previousToDate: Self.sums(previousAll.filter { item in
                let day = Self.soldDay(item)
                guard day.count >= 10, let number = Int(day.dropFirst(8).prefix(2)) else { return false }
                return number <= cutoffDay
            })
        )

        byCategory = Self.groups(sold, \.category)
        byBrand = Self.groups(sold, \.brand)
        byPlatform = Self.groups(sold, \.platform)
        byPayment = Self.groups(sold, \.paymentMethod)
        byStatus = ItemStatus.allCases.map { status in
            StatusCount(status: status, count: items.filter { $0.status == status }.count)
        }

        // Ladenhüter: reservierte Artikel sind so gut wie verkauft und zählen nicht.
        let dead = unsold
            .filter { $0.status != .reserviert }
            .compactMap { item -> DeadItem? in
                let start = Self.nonEmpty(item.listedDate) ?? Self.nonEmpty(item.purchaseDate)
                    ?? String((item.createdAt ?? "").prefix(10))
                guard let days = Day.diff(start, today), days >= deadDays else { return nil }
                return DeadItem(id: item.id, title: item.title, status: item.status,
                                purchasePrice: item.purchasePrice ?? 0, days: days)
            }
            .sorted { $0.days != $1.days ? $0.days > $1.days : $0.title < $1.title }
        deadStock = Array(dead.prefix(10))
        deadTotal = dead.count
        deadCapital = dead.reduce(0) { $0 + $1.purchasePrice }
    }

    // MARK: Regeln wie auf dem Server

    /// Verkaufstag: „Verkauft am“, ersatzweise der Anlegetag.
    static func soldDay(_ item: Item) -> String {
        nonEmpty(item.soldDate) ?? String((item.createdAt ?? "").prefix(10))
    }

    /// Gewinn mit leeren Werten als 0.
    static func profit(_ item: Item) -> Double {
        (item.soldPrice ?? 0) - (item.purchasePrice ?? 0) - (item.fees ?? 0) - (item.shippingCost ?? 0)
    }

    private static func sums(_ items: [Item]) -> Sums {
        Sums(count: items.count, revenue: items.reduce(0) { $0 + ($1.soldPrice ?? 0) },
             profit: items.reduce(0) { $0 + profit($1) })
    }

    /// Nach Gewinn sortiert, bei Gleichstand nach Name. Leere Werte heißen „—“.
    private static func groups(_ sold: [Item], _ key: KeyPath<Item, String?>) -> [Group] {
        var result: [String: Group] = [:]
        for item in sold {
            let name = nonEmpty(item[keyPath: key]) ?? groupPlaceholder
            var group = result[name] ?? Group(name: name)
            group.count += 1
            group.revenue += item.soldPrice ?? 0
            group.profit += profit(item)
            result[name] = group
        }
        return result.values.sorted { $0.profit != $1.profit ? $0.profit > $1.profit : $0.name < $1.name }
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

/// Datumshilfen für Tage als Text („JJJJ-MM-TT“) und Monate („JJJJ-MM“), wie in `server.js`.
enum Day {
    /// Der Tag von `date` in der Zeitzone von `calendar`.
    static func string(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func periodStart(_ period: StatsPeriod, today: String) -> String? {
        let month = String(today.prefix(7))
        switch period {
        case .month: return month + "-01"
        case .threeMonths: return shiftMonth(month, by: -2) + "-01"
        case .year: return String(today.prefix(4)) + "-01-01"
        case .all: return nil
        }
    }

    /// Tage von `a` bis `b` (Kalendertage, ohne Zeitzone). `nil`, wenn ein Datum nicht lesbar ist.
    static func diff(_ a: String, _ b: String) -> Int? {
        guard let start = dayNumber(a), let end = dayNumber(b) else { return nil }
        return end - start
    }

    /// Laufende Tagesnummer eines Datums „JJJJ-MM-TT“ (proleptischer Gregorianischer Kalender).
    static func dayNumber(_ text: String) -> Int? {
        let parts = text.prefix(10).split(separator: "-")
        guard text.count >= 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        // Tage seit 1970-01-01 (Algorithmus „days from civil“).
        let year = m <= 2 ? y - 1 : y
        let era = (year >= 0 ? year : year - 399) / 400
        let yoe = year - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func isMonthKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        return key.count == 7 && parts.count == 2 && parts[0].count == 4 && parts[1].count == 2
            && parts.allSatisfy { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    static func shiftMonth(_ key: String, by months: Int) -> String {
        let (y, m) = yearMonth(key)
        let index = y * 12 + (m - 1) + months
        let year = index >= 0 ? index / 12 : (index - 11) / 12
        return String(format: "%04d-%02d", year, index - year * 12 + 1)
    }

    static func monthSpan(_ a: String, _ b: String) -> Int {
        let (ya, ma) = yearMonth(a)
        let (yb, mb) = yearMonth(b)
        return (yb - ya) * 12 + mb - ma
    }

    static func monthRange(_ from: String, _ to: String) -> [String] {
        let span = monthSpan(from, to)
        guard span >= 0 else { return [] }
        return (0...span).map { shiftMonth(from, by: $0) }
    }

    static func daysInMonth(_ key: String) -> Int {
        let (y, m) = yearMonth(key)
        switch m {
        case 2: return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    private static func yearMonth(_ key: String) -> (Int, Int) {
        (Int(key.prefix(4)) ?? 0, Int(key.dropFirst(5).prefix(2)) ?? 1)
    }
}
