import XCTest
@testable import ResellerApp

/// `DashboardStats` mit festen Artikeln und festem „jetzt“. Die erwarteten Werte folgen den Regeln von `/api/stats`.
final class DashboardStatsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func item(
        _ title: String, _ status: ItemStatus = .verkauft, buy: Double? = nil, sell: Double? = nil,
        fees: Double? = nil, ship: Double? = nil, purchased: String? = nil, listing: Double? = nil,
        listed: String? = nil, sold: String? = nil, platform: String? = nil, category: String? = nil,
        brand: String? = nil, payment: String? = nil, paid: Bool = true, created: String = "2026-01-01 10:00:00"
    ) -> Item {
        Item(id: UUID(), title: title, category: category, brand: brand, status: status, purchasePrice: buy,
             purchaseDate: purchased, listingPrice: listing, listedDate: listed, soldPrice: sell, soldDate: sold,
             platform: platform, paymentMethod: payment, paymentStatus: paid ? "bezahlt" : "offen", fees: fees,
             shippingCost: ship, createdAt: created, images: [])
    }

    /// Bestand für die meisten Tests („jetzt“ ist der 31.03.2026).
    private lazy var items: [Item] = [
        item("A", buy: 10, sell: 30, fees: 2, ship: 3, listing: 35, listed: "2026-03-01", sold: "2026-03-11",
             platform: "Vinted", category: "Hosen", brand: "Levis", payment: "PayPal"),
        item("B", .versendet, buy: 20, sell: 15, listing: 15, listed: "2026-03-20", sold: "2026-03-20",
             platform: "eBay", category: "", brand: "Nike", paid: false),
        item("C", .zuVersenden, buy: 5, sell: 5, sold: "2026-02-27", platform: "Vinted", paid: false),
        item("D ohne Verkaufspreis", .verkauft, buy: 7),
        item("E", .lager, buy: 8, listing: 20, listed: "2026-01-01"),
        item("F", .online, buy: 12, purchased: "2025-12-01"),
        item("G", .reserviert, buy: 30, listing: 50, listed: "2025-01-01"),
        item("H", buy: 40, sell: 100, sold: "2025-12-24", platform: "Vinted", payment: "PayPal"),
    ]

    private func stats(_ period: StatsPeriod = .all, deadDays: Int = 60, now: Date? = nil, items: [Item]? = nil) -> DashboardStats {
        DashboardStats(items: items ?? self.items, period: period, deadDays: deadDays,
                       now: now ?? date(2026, 3, 31), calendar: calendar)
    }

    func testTotalsForAllTime() {
        let t = stats().totals
        XCTAssertEqual(t.items, 8)
        XCTAssertEqual(t.sold, 4, "ohne Verkaufspreis zählt nicht als Verkauf")
        XCTAssertEqual(t.unsold, 3)
        XCTAssertEqual(t.revenue, 150)
        XCTAssertEqual(t.cost, 75)
        XCTAssertEqual(t.fees, 5)
        XCTAssertEqual(t.profit, 70)
        XCTAssertEqual(t.margin, 70.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(t.roi, 70.0 / 75, accuracy: 1e-9)
        XCTAssertEqual(t.avgProfit, 17.5)
        XCTAssertEqual(t.stockValue, 50, "Lager, Online und Reserviert")
        XCTAssertEqual(t.openPayments, 20, "B und C sind nicht bezahlt")
        XCTAssertEqual(t.avgSalePrice, 37.5)
    }

    func testAdditionalKeyFigures() {
        let t = stats().totals
        XCTAssertEqual(t.avgStandtime, 5, "A 10 Tage, B 0 Tage")
        XCTAssertEqual(t.avgPriceDiff, -2.5, "A −5 €, B ±0 €")
        XCTAssertEqual(t.winners, 2)
        XCTAssertEqual(t.losers, 1)
        XCTAssertEqual(t.hitRate, 0.5)
        XCTAssertEqual(t.avgWin, 37.5)
        XCTAssertEqual(t.avgLoss, -5)
        XCTAssertEqual(t.profitPerStandDay!, 10.0 / 11, accuracy: 1e-9, "B zählt mindestens 1 Tag")
        XCTAssertEqual(t.openExpectedProfit, 32, "E 12 €, G 20 €")
        XCTAssertEqual(t.openPricedCount, 2)
        XCTAssertEqual(t.openUnpricedCount, 1)
    }

    func testPeriods() {
        XCTAssertEqual(stats(.month).from, "2026-03-01")
        XCTAssertEqual(stats(.month).totals.sold, 2)
        XCTAssertEqual(stats(.threeMonths).from, "2026-01-01")
        XCTAssertEqual(stats(.threeMonths).totals.sold, 3)
        XCTAssertEqual(stats(.year).from, "2026-01-01")
        XCTAssertNil(stats(.all).from)
        XCTAssertEqual(stats(.month).totals.openPayments, 20, "offene Zahlungen immer über alle Zeiträume")
        XCTAssertEqual(stats(.month).totals.stockValue, 50, "Lagerwert immer aktueller Stand")
    }

    func testThreeMonthsAcrossNewYear() {
        XCTAssertEqual(stats(.threeMonths, now: date(2026, 1, 15)).from, "2025-11-01")
    }

    func testMonthlyListFillsGaps() {
        let monthly = stats().monthly
        XCTAssertEqual(monthly.map(\.month), ["2025-12", "2026-01", "2026-02", "2026-03"])
        XCTAssertEqual(monthly[1].count, 0)
        let march = monthly[3]
        XCTAssertEqual(march.count, 2)
        XCTAssertEqual(march.revenue, 45)
        XCTAssertEqual(march.cost, 30)
        XCTAssertEqual(march.fees, 5)
        XCTAssertEqual(march.profit, 10)
        XCTAssertEqual(stats(.threeMonths).monthly.map(\.month), ["2026-01", "2026-02", "2026-03"])
    }

    func testMonthlyListRunsToCurrentMonthEvenWithoutSales() {
        let monthly = stats(now: date(2026, 6, 2)).monthly
        XCTAssertEqual(monthly.last?.month, "2026-06")
        XCTAssertEqual(monthly.count, 7)
    }

    func testMoreThan240MonthsShowsOnlyMonthsWithSales() {
        let old = item("Uralt", sell: 10, sold: "1990-01-05")
        let monthly = stats(items: items + [old]).monthly
        XCTAssertEqual(monthly.map(\.month), ["1990-01", "2025-12", "2026-02", "2026-03"])
    }

    func testThisMonthComparesWithPreviousMonthUpToTheSameDay() {
        let list = [
            item("März", sell: 50, sold: "2026-03-10"),
            item("Feb früh", sell: 20, sold: "2026-02-14"),
            item("Feb spät", sell: 30, sold: "2026-02-20"),
        ]
        let m = stats(.year, now: date(2026, 3, 15), items: list).thisMonth
        XCTAssertEqual(m.month, "2026-03")
        XCTAssertEqual(m.sums, .init(count: 1, revenue: 50, profit: 50))
        XCTAssertEqual(m.previousMonth, "2026-02")
        XCTAssertEqual(m.cutoffDay, 15)
        XCTAssertEqual(m.previousToDate.count, 1, "nur bis zum 15.")
        XCTAssertEqual(m.previousFull.count, 2)
        XCTAssertEqual(m.previousFull.revenue, 50)
    }

    func testCutoffDayIsAtMostTheLastDayOfThePreviousMonth() {
        let m = stats().thisMonth
        XCTAssertEqual(m.cutoffDay, 28, "31. März, der Februar hat 28 Tage")
        XCTAssertEqual(m.previousToDate.count, 1)
        XCTAssertEqual(stats(now: date(2026, 1, 10)).thisMonth.previousMonth, "2025-12")
    }

    func testTodayUsesTheTimeZoneOfTheCalendar() {
        // 31.03. 23:30 UTC ist in Berlin schon der 1. April.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = utc.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 23, minute: 30))!
        XCTAssertEqual(stats(now: now).thisMonth.month, "2026-04")
    }

    func testSoldDayFallsBackToCreationDay() {
        let noDate = item("Ohne Datum", sell: 10, created: "2026-03-05 09:00:00")
        XCTAssertEqual(DashboardStats.soldDay(noDate), "2026-03-05")
        XCTAssertEqual(stats(.month, items: [noDate]).totals.sold, 1)
    }

    func testGroupsSortedByProfitWithPlaceholderForEmptyValues() {
        let s = stats()
        XCTAssertEqual(s.byPlatform.map(\.name), ["Vinted", "eBay"])
        XCTAssertEqual(s.byPlatform[0].count, 3)
        XCTAssertEqual(s.byPlatform[0].profit, 75)
        XCTAssertEqual(s.byPlatform[0].revenue, 135)
        XCTAssertEqual(s.byPlatform[0].margin, 75.0 / 135, accuracy: 1e-9)
        XCTAssertEqual(s.byCategory.map(\.name), ["—", "Hosen"], "leer und fehlend zählen zusammen als —")
        XCTAssertEqual(s.byCategory[0].count, 3)
        XCTAssertEqual(s.byPayment.map(\.name), ["PayPal", "—"])
        XCTAssertEqual(s.byBrand.first?.name, "—")
    }

    func testStatusCountsCoverAllItems() {
        let counts = Dictionary(uniqueKeysWithValues: stats().byStatus.map { ($0.status, $0.count) })
        XCTAssertEqual(counts, [.lager: 1, .online: 1, .reserviert: 1, .zuVersenden: 1, .versendet: 1, .verkauft: 3])
        XCTAssertEqual(stats().byStatus.map(\.status), ItemStatus.allCases, "feste Reihenfolge")
    }

    func testDeadStock() {
        let s = stats()
        XCTAssertEqual(s.deadStock.map(\.title), ["F", "E"], "älteste zuerst, reservierte nicht")
        XCTAssertEqual(s.deadStock.map(\.days), [120, 89], "F ab Kaufdatum, E ab Online seit")
        XCTAssertEqual(s.deadTotal, 2)
        XCTAssertEqual(s.deadCapital, 20)
        XCTAssertEqual(stats(deadDays: 100).deadStock.map(\.title), ["F"])
    }

    func testDeadStockBoundaryAndCreationDayFallback() {
        // 30.01. bis 31.03. sind genau 60 Tage: zählt ab 60 Tagen.
        let item = item("Neu angelegt", .lager, buy: 5, created: "2026-01-30 23:30:00")
        XCTAssertEqual(stats(deadDays: 60, items: [item]).deadStock.first?.days, 60)
        XCTAssertTrue(stats(deadDays: 61, items: [item]).deadStock.isEmpty)
    }

    func testDeadStockShowsTheTenOldest() {
        let list = (1...12).map { item("Alt \($0)", .online, buy: 1, listed: String(format: "2025-01-%02d", $0)) }
        let s = stats(items: list)
        XCTAssertEqual(s.deadStock.count, 10)
        XCTAssertEqual(s.deadStock.first?.title, "Alt 1")
        XCTAssertEqual(s.deadTotal, 12)
        XCTAssertEqual(s.deadCapital, 12)
    }

    func testWithoutSales() {
        let s = stats(items: [item("Nur Lager", .lager, buy: 5)])
        XCTAssertEqual(s.totals.sold, 0)
        XCTAssertEqual(s.totals.margin, 0)
        XCTAssertEqual(s.totals.roi, 0)
        XCTAssertNil(s.totals.hitRate)
        XCTAssertNil(s.totals.avgStandtime)
        XCTAssertNil(s.totals.avgSalePrice)
        XCTAssertEqual(s.monthly.map(\.month), ["2026-03"])
        XCTAssertTrue(s.byPlatform.isEmpty)
    }
}

final class DayTests: XCTestCase {
    func testDiff() {
        XCTAssertEqual(Day.dayNumber("1970-01-01"), 0)
        XCTAssertEqual(Day.diff("2026-01-01", "2026-03-31"), 89)
        XCTAssertEqual(Day.diff("2024-02-28", "2024-03-01"), 2, "Schaltjahr")
        XCTAssertEqual(Day.diff("2026-03-20", "2026-03-11"), -9)
        XCTAssertNil(Day.diff("", "2026-03-11"))
        XCTAssertNil(Day.diff("kaputt", "2026-03-11"))
    }

    func testMonths() {
        XCTAssertEqual(Day.shiftMonth("2026-01", by: -2), "2025-11")
        XCTAssertEqual(Day.shiftMonth("2025-12", by: 1), "2026-01")
        XCTAssertEqual(Day.monthSpan("2025-11", "2026-02"), 3)
        XCTAssertEqual(Day.monthRange("2025-11", "2026-02"), ["2025-11", "2025-12", "2026-01", "2026-02"])
        XCTAssertEqual(Day.daysInMonth("2024-02"), 29)
        XCTAssertEqual(Day.daysInMonth("2026-02"), 28)
        XCTAssertEqual(Day.daysInMonth("2026-04"), 30)
        XCTAssertTrue(Day.isMonthKey("2026-03"))
        XCTAssertFalse(Day.isMonthKey("2026-3-"))
        XCTAssertFalse(Day.isMonthKey(""))
    }
}

/// Einstellungen: Format des Servers, Prüfung, beide Speicher-Varianten und der `ItemStore`.
final class DashboardSettingsTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        StubURLProtocol.lastRequest = nil
        StubURLProtocol.lastBody = nil
    }

    private func decode(_ json: String) throws -> DashboardSettings {
        try JSONDecoder().decode(DashboardSettings.self, from: Data(json.utf8))
    }

    private func serverRepository() -> ServerRepository {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return ServerRepository(client: APIClient(baseURL: URL(string: "http://server:3000")!,
                                                  session: URLSession(configuration: config)))
    }

    func testDecodesServerFormat() throws {
        let s = try decode(#"{"default_period":"3m","dead_days":45,"monthly_goal":500}"#)
        XCTAssertEqual(s, DashboardSettings(defaultPeriod: .threeMonths, deadDays: 45, monthlyGoal: 500))
    }

    func testInvalidOrMissingValuesFallBackOneByOne() throws {
        XCTAssertEqual(try decode(#"{"default_period":"woche","dead_days":3,"monthly_goal":-1}"#), DashboardSettings())
        XCTAssertEqual(try decode(#"{}"#), DashboardSettings())
        XCTAssertEqual(try decode(#"{"dead_days":90,"monthly_goal":null}"#).deadDays, 90)
    }

    func testEncodesGoalAsNullWhenOff() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(DashboardSettings())) as? [String: Any])
        XCTAssertEqual(json["default_period"] as? String, "all")
        XCTAssertEqual(json["dead_days"] as? Int, 60)
        XCTAssertTrue(json["monthly_goal"] is NSNull, "null schaltet das Ziel auch auf dem Server aus")
    }

    func testValidationLikeTheServer() throws {
        XCTAssertThrowsError(try DashboardSettings(deadDays: 6).validated()) {
            XCTAssertEqual($0.localizedDescription, "Ladenhüter-Grenze: ganze Zahl von 7 bis 365 Tagen")
        }
        XCTAssertThrowsError(try DashboardSettings(deadDays: 366).validated())
        XCTAssertThrowsError(try DashboardSettings(monthlyGoal: 0).validated()) {
            XCTAssertEqual($0.localizedDescription, "Monatsziel: Betrag über 0 € oder leer lassen")
        }
        XCTAssertEqual(try DashboardSettings(monthlyGoal: 12.346).validated().monthlyGoal, 12.35, "auf Cent gerundet")
        XCTAssertNil(try DashboardSettings(deadDays: 7).validated().monthlyGoal)
    }

    func testServerLoadsAndSaves() async throws {
        StubURLProtocol.handler = { request in
            request.httpMethod == "GET"
                ? (200, Data(#"{"default_period":"year","dead_days":30,"monthly_goal":250.5}"#.utf8))
                : (200, Data(#"{"default_period":"month","dead_days":90,"monthly_goal":null}"#.utf8))
        }
        let repository = serverRepository()
        let loaded = try await repository.loadSettings()
        XCTAssertEqual(loaded, DashboardSettings(defaultPeriod: .year, deadDays: 30, monthlyGoal: 250.5))
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/settings")

        let saved = try await repository.saveSettings(DashboardSettings(defaultPeriod: .month, deadDays: 90))
        XCTAssertEqual(saved, DashboardSettings(defaultPeriod: .month, deadDays: 90))
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "PUT")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(StubURLProtocol.lastBody)) as? [String: Any])
        XCTAssertEqual(body["default_period"] as? String, "month")
        XCTAssertEqual(body["dead_days"] as? Int, 90)
        XCTAssertTrue(body["monthly_goal"] is NSNull)
    }

    func testOldServerWithoutSettingsGivesDefaults() async throws {
        StubURLProtocol.handler = { _ in (404, Data(#"{"error":"Nicht gefunden"}"#.utf8)) }
        let loaded = try await serverRepository().loadSettings()
        XCTAssertEqual(loaded, DashboardSettings())
    }

    func testLocalSettingsStayOnTheDevice() async throws {
        let suite = "DashboardSettingsTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var repository = LocalRepository(database: try LocalDatabase.inMemory(), photosFolder: URL(fileURLWithPath: "/tmp"))
        repository.settingsSuite = suite
        let initial = try await repository.loadSettings()
        XCTAssertEqual(initial, DashboardSettings(), "Standardwerte, solange nichts gespeichert ist")

        let wanted = DashboardSettings(defaultPeriod: .threeMonths, deadDays: 21, monthlyGoal: 300)
        _ = try await repository.saveSettings(wanted)
        let reloaded = try await repository.loadSettings()
        XCTAssertEqual(reloaded, wanted)
    }

    @MainActor
    func testStoreValidatesBeforeSaving() async throws {
        let repository = FakeRepository()
        let store = ItemStore(repository: repository)
        do {
            try await store.saveSettings(DashboardSettings(deadDays: 2))
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error as? DashboardSettings.ValidationError, .deadDays)
        }
        XCTAssertTrue(repository.savedSettings.isEmpty, "nichts gespeichert")
        XCTAssertEqual(store.settings, DashboardSettings(), "alter Stand bleibt")

        try await store.saveSettings(DashboardSettings(deadDays: 30, monthlyGoal: 99.999))
        XCTAssertEqual(repository.savedSettings, [DashboardSettings(deadDays: 30, monthlyGoal: 100)])
        XCTAssertEqual(store.settings.deadDays, 30)
    }

    @MainActor
    func testStoreUsesDefaultsWithNoticeWhenLoadingFails() async {
        let repository = FakeRepository()
        repository.settingsError = APIError.network("Der Server ist nicht erreichbar.")
        let store = ItemStore(repository: repository)
        await store.loadSettings()
        XCTAssertEqual(store.settings, DashboardSettings())
        XCTAssertEqual(store.settingsNotice, "Einstellungen nicht geladen, es gelten die Standardwerte. Der Server ist nicht erreichbar.")

        repository.settingsError = nil
        repository.storedSettings = DashboardSettings(deadDays: 45)
        await store.loadSettings()
        XCTAssertEqual(store.settings.deadDays, 45)
        XCTAssertNil(store.settingsNotice)
    }
}

/// Texte im Dashboard wie in der Webapp.
final class DashboardFormattingTests: XCTestCase {
    func testMonthTexts() {
        XCTAssertEqual(MonthText.long("2026-12"), "Dezember 2026")
        XCTAssertEqual(MonthText.name("2026-03"), "März")
        XCTAssertEqual(MonthText.short("2026-03"), "Mär 26")
        XCTAssertEqual(MonthText.short("2026-12"), "Dez 26")
        XCTAssertEqual(MonthText.long("kaputt"), "kaputt")
    }

    func testAmountsAndCounts() {
        // Vor „€“ steht ein geschütztes Leerzeichen (U+00A0), damit der Betrag nicht umbricht.
        XCTAssertEqual(42.0.eurSigned, "+42,00\u{A0}€")
        XCTAssertEqual((-5.0).eurSigned, "−5,00\u{A0}€", "echtes Minuszeichen")
        XCTAssertEqual(0.0.eurSigned, "0,00\u{A0}€")
        XCTAssertEqual(1234.6.eurRounded, "1.235\u{A0}€")
        XCTAssertEqual(salesText(1), "1 Verkauf")
        XCTAssertEqual(salesText(3), "3 Verkäufe")
    }
}
