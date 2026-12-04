import XCTest
@testable import ResellerApp

/// Testdaten für die Verkäufe. „Jetzt“ ist der 31.03.2026, Zeitzone Berlin.
enum SalesFixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    static let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 12))!

    static func item(
        _ title: String, _ status: ItemStatus = .verkauft, buy: Double? = nil, sell: Double? = nil,
        fees: Double? = nil, ship: Double? = nil, listed: String? = nil, sold: String? = nil,
        platform: String? = nil, category: String? = nil, brand: String? = nil,
        created: String = "2026-01-01 10:00:00"
    ) -> Item {
        Item(id: UUID(), title: title, category: category, brand: brand, status: status, purchasePrice: buy,
             purchaseDate: nil, listingPrice: nil, listedDate: listed, soldPrice: sell, soldDate: sold,
             platform: platform, paymentMethod: nil, paymentStatus: "bezahlt", fees: fees,
             shippingCost: ship, createdAt: created, images: [])
    }

    static let items: [Item] = [
        item("A", buy: 10, sell: 30, fees: 2, ship: 3, listed: "2026-03-01", sold: "2026-03-11",
             platform: "Vinted", category: "Hosen", brand: "Levis"),
        item("B", .versendet, buy: 20, sell: 15, listed: "2026-03-20", sold: "2026-03-20", platform: "eBay"),
        item("C", .zuVersenden, buy: 5, sell: 5, sold: "2026-02-27", platform: "Vinted"),
        item("D ohne Verkaufspreis", .verkauft, buy: 7),
        item("E", .lager, buy: 8),
        item("H", buy: 40, sell: 100, sold: "2025-12-24", platform: "Vinted"),
        item("I", buy: 3, sell: 0, created: "2026-03-15 09:00:00"),
        item("J", buy: 10, sell: 20, listed: "2026-03-10", sold: "2026-03-05"),
    ]

    static func stats(_ period: StatsPeriod = .all, items: [Item] = items) -> SalesStats {
        SalesStats(items: items, period: period, now: now, calendar: calendar)
    }
}

/// `SalesStats` mit festen Artikeln. Die erwarteten Werte folgen `/api/sales` und `public/analysis.js`.
final class SalesStatsTests: XCTestCase {
    private func stats(_ period: StatsPeriod = .all, items: [Item] = SalesFixture.items) -> SalesStats {
        SalesFixture.stats(period, items: items)
    }

    private func item(_ title: String, sell: Double, sold: String, buy: Double = 0, platform: String? = nil,
                      created: String = "2026-01-01 10:00:00") -> Item {
        SalesFixture.item(title, buy: buy, sell: sell, sold: sold, platform: platform, created: created)
    }

    func testSalesAndTotalsLikeTheServer() {
        let s = stats()
        XCTAssertEqual(Set(s.sales.map(\.title)), ["A", "B", "C", "H", "I", "J"], "ohne Verkaufspreis und unverkauft zählen nicht")
        XCTAssertEqual(s.totals.count, 6)
        XCTAssertEqual(s.totals.revenue, 170)
        XCTAssertEqual(s.totals.cost, 88)
        XCTAssertEqual(s.totals.fees, 5)
        XCTAssertEqual(s.totals.profit, 77)
    }

    func testSaleRow() throws {
        let sales = stats().sales
        let a = try XCTUnwrap(sales.first { $0.title == "A" })
        XCTAssertEqual(a.costs, 5)
        XCTAssertEqual(a.profit, 15, "30 − 10 − 2 − 3")
        XCTAssertEqual(a.margin!, 0.5, accuracy: 1e-9)
        XCTAssertEqual(a.standtime, 10)
        XCTAssertEqual(a.soldDate, "2026-03-11")
        XCTAssertEqual(a.platform, "Vinted")
        XCTAssertEqual(a.brand, "Levis")
        XCTAssertEqual(a.category, "Hosen")

        let i = try XCTUnwrap(sales.first { $0.title == "I" })
        XCTAssertNil(i.margin, "Verkaufspreis 0: keine Marge")
        XCTAssertEqual(i.soldDate, "2026-03-15", "ohne Verkaufsdatum zählt der Anlegetag")
        XCTAssertEqual(i.platform, "")
        XCTAssertNil(i.standtime)

        XCTAssertNil(sales.first { $0.title == "J" }?.standtime, "negative Standzeit fällt weg")
        XCTAssertEqual(sales.first { $0.title == "B" }?.standtime, 0)
    }

    func testOrderNewestFirstWithTieBreak() {
        XCTAssertEqual(stats().sales.map(\.title), ["B", "I", "A", "J", "C", "H"])

        let sameDay = [
            item("alt", sell: 1, sold: "2026-03-10", created: "2026-03-01 10:00:00"),
            item("neu b", sell: 1, sold: "2026-03-10", created: "2026-03-02 10:00:00"),
            item("neu a", sell: 1, sold: "2026-03-10", created: "2026-03-02 10:00:00"),
        ]
        XCTAssertEqual(stats(items: sameDay).sales.map(\.title), ["neu a", "neu b", "alt"])
    }

    func testPeriodFiltersBySoldDay() {
        let month = stats(.month)
        XCTAssertEqual(Set(month.sales.map(\.title)), ["A", "B", "I", "J"])
        XCTAssertEqual(month.from, "2026-03-01")
        XCTAssertEqual(month.cumulative.map(\.day), ["2026-03-05", "2026-03-11", "2026-03-15", "2026-03-20"],
                       "I erscheint über den Anlegetag")

        let year = stats(.year)
        XCTAssertFalse(year.sales.contains { $0.title == "H" })
        XCTAssertEqual(year.sales.count, 5)
        XCTAssertEqual(year.from, "2026-01-01")

        XCTAssertNil(stats(.all).from)
    }

    func testCumulative() {
        let rows = [
            item("später", sell: 0, sold: "2026-03-05", buy: 1),
            item("eins", sell: 0.1, sold: "2026-03-02"),
            item("zwei", sell: 0.2, sold: "2026-03-02"),
        ]
        let days = stats(items: rows).cumulative
        XCTAssertEqual(days.map(\.day), ["2026-03-02", "2026-03-05"])
        XCTAssertEqual(days.map(\.count), [2, 1])
        XCTAssertEqual(days.map(\.profit), [0.3, -1], "auf Cent gerundet")
        XCTAssertEqual(days.map(\.total), [0.3, -0.7])
    }

    func testBestAndWorstDoNotOverlap() {
        let s = stats()
        XCTAssertEqual(s.best.map(\.title), ["H", "A", "J", "C", "I"])
        XCTAssertEqual(s.worst.map(\.title), ["B"])

        let twelve = (1...12).map { item("S\($0)", sell: Double($0), sold: String(format: "2026-03-%02d", $0)) }
        let many = stats(items: twelve)
        XCTAssertEqual(many.best.map(\.title), ["S12", "S11", "S10", "S9", "S8"])
        XCTAssertEqual(many.worst.map(\.title), ["S1", "S2", "S3", "S4", "S5"])
        XCTAssertTrue(Set(many.best.map(\.id)).isDisjoint(with: many.worst.map(\.id)))

        let tie = stats(items: [item("T1", sell: 5, sold: "2026-03-10"), item("T2", sell: 5, sold: "2026-03-12")])
        XCTAssertEqual(tie.best.map(\.title), ["T2", "T1"], "Gleichstand behält die Listenreihenfolge")
        XCTAssertEqual(tie.worst.map(\.title), [], "keiner steht in beiden Listen")
    }

    func testGroupsWithOthersAndPlaceholder() {
        let platforms = stats().groups(by: .platform)
        XCTAssertEqual(platforms.map(\.name), ["Vinted", "Ohne Angabe", "eBay"])
        XCTAssertEqual(platforms.map(\.count), [3, 2, 1])
        XCTAssertEqual(platforms.map(\.profit), [75, 7, -5])
        XCTAssertEqual(platforms.first?.revenue, 135)
        XCTAssertEqual(stats().groups(by: .brand).map(\.name), ["Ohne Angabe", "Levis"])

        let nine = (0...8).map { item("P\($0)", sell: Double($0), sold: "2026-03-10", platform: "P\($0)") }
        let grouped = stats(items: nine).groups(by: .platform)
        XCTAssertEqual(grouped.map(\.name), ["P8", "P7", "P6", "P5", "P4", "P3", "P2", "Weitere (2)"])
        XCTAssertEqual(grouped.last?.count, 2)
        XCTAssertEqual(grouped.last?.revenue, 1)
        XCTAssertEqual(grouped.last?.profit, 1)

        let eight = stats(items: Array(nine.dropFirst())).groups(by: .platform)
        XCTAssertEqual(eight.count, 8)
        XCTAssertFalse(eight.contains { $0.name.hasPrefix("Weitere") })

        let tie = stats(items: [item("x", sell: 1, sold: "2026-03-10", platform: "b"),
                                item("y", sell: 1, sold: "2026-03-10", platform: "a")])
        XCTAssertEqual(tie.groups(by: .platform).map(\.name), ["a", "b"], "Gleichstand nach Name")
    }

    func testPlatforms() {
        XCTAssertEqual(stats().platforms, ["eBay", "Vinted"])
        let rows = ["Vinted", "Bluse", "Ärmel", "", "Vinted"].map { item("x", sell: 1, sold: "2026-03-10", platform: $0) }
        XCTAssertEqual(stats(items: rows).platforms, ["Ärmel", "Bluse", "Vinted"], "eindeutig, ohne leere, deutsch sortiert")
    }
}

/// Suche, Plattform-Filter, Sortierung und Summe wie die Tabelle in `public/sales.js`.
final class SalesQueryTests: XCTestCase {
    /// Reihenfolge: B, I, A, J, C, H
    private let sales = SalesFixture.stats().sales

    private func titles(_ query: SalesQuery, _ sales: [SalesStats.Sale]? = nil) -> [String] {
        query.apply(sales ?? self.sales).map(\.title)
    }

    func testSearchInTitleBrandCategoryPlatform() {
        var query = SalesQuery()
        query.search = "levis"
        XCTAssertEqual(titles(query), ["A"], "Marke")
        query.search = "hosen"
        XCTAssertEqual(titles(query), ["A"], "Kategorie")
        query.search = "  VINTED "
        XCTAssertEqual(titles(query), ["A", "C", "H"], "Plattform, Groß/Klein und Leerzeichen egal")
        query.search = "j"
        XCTAssertEqual(titles(query), ["J"], "Titel")
        query.search = ""
        XCTAssertEqual(titles(query).count, 6)
    }

    func testPlatformFilterIsExact() {
        let rows = SalesFixture.stats(items: [
            SalesFixture.item("eins", sell: 1, sold: "2026-03-10", platform: "Vinted"),
            SalesFixture.item("zwei", sell: 1, sold: "2026-03-09", platform: "Vinted Pro"),
        ]).sales
        var query = SalesQuery()
        query.platform = "Vinted"
        XCTAssertEqual(titles(query, rows), ["eins"])
        query.platform = nil
        XCTAssertEqual(titles(query, rows), ["eins", "zwei"])
    }

    func testSortDirectionRules() {
        var query = SalesQuery()
        XCTAssertEqual(query.sortKey, .soldDate)
        XCTAssertFalse(query.ascending, "neueste zuerst")
        query.sort(by: .profit)
        XCTAssertEqual(query.sortKey, .profit)
        XCTAssertFalse(query.ascending, "Zahlen: groß zuerst")
        query.sort(by: .profit)
        XCTAssertTrue(query.ascending, "gleiche Spalte dreht um")
        query.sort(by: .title)
        XCTAssertTrue(query.ascending, "Text: A → Z")
        query.sort(by: .platform)
        XCTAssertTrue(query.ascending)
        query.sort(by: .soldDate)
        XCTAssertFalse(query.ascending)
    }

    func testSortValuesLikeTheWebapp() {
        var query = SalesQuery()
        query.sortKey = .margin
        XCTAssertEqual(titles(query), ["H", "A", "J", "C", "B", "I"], "ohne Marge hinten, Gleichstand A/J in Listenreihenfolge")
        query.ascending = true
        XCTAssertEqual(titles(query), ["I", "B", "C", "A", "J", "H"], "Gleichstand bleibt auch aufsteigend in Listenreihenfolge")

        query = SalesQuery()
        query.sortKey = .standtime
        XCTAssertEqual(titles(query), ["A", "B", "I", "J", "C", "H"], "ohne Standzeit zählt wie −1")

        query = SalesQuery()
        query.sort(by: .title)
        let rows = ["b", "A", "c"].map { SalesFixture.item($0, sell: 1, sold: "2026-03-10") }
        XCTAssertEqual(titles(query, SalesFixture.stats(items: rows).sales), ["A", "b", "c"], "ohne Groß/Klein")

        query = SalesQuery()
        query.sortKey = .costs
        XCTAssertEqual(titles(query).first, "A")
    }

    func testDropUnknownPlatform() {
        var query = SalesQuery()
        query.platform = "eBay"
        query.dropUnknownPlatform(["Vinted"])
        XCTAssertNil(query.platform, "im neuen Zeitraum nicht mehr vorhanden")
        query.platform = "Vinted"
        query.dropUnknownPlatform(["Vinted"])
        XCTAssertEqual(query.platform, "Vinted")
    }

    func testSummary() {
        let sum = SalesSummary(sales)
        XCTAssertEqual(sum.count, 6)
        XCTAssertEqual(sum.purchase, 88)
        XCTAssertEqual(sum.revenue, 170)
        XCTAssertEqual(sum.costs, 5)
        XCTAssertEqual(sum.profit, 77)
        XCTAssertEqual(sum.margin!, 77.0 / 170, accuracy: 1e-9)
        XCTAssertEqual(sum.avgStandtime, 5, "nur A (10) und B (0) haben eine Standzeit")

        let onlyZero = SalesSummary(sales.filter { $0.title == "I" })
        XCTAssertNil(onlyZero.margin, "Umsatz 0")
        XCTAssertNil(onlyZero.avgStandtime)
        XCTAssertEqual(SalesSummary([]).count, 0)
    }
}

/// Dashboard und Verkäufe teilen den Zeitraum, wie in der Webapp.
final class SharedPeriodTests: XCTestCase {
    @MainActor
    func testPeriodFollowsSettingsUntilChosenAndResetsOnConfigure() async {
        let repository = FakeRepository()
        repository.storedSettings = DashboardSettings(defaultPeriod: .year)
        let store = ItemStore(repository: repository)
        XCTAssertEqual(store.activePeriod, .all, "vor dem Laden der Standard")
        await store.loadSettings()
        XCTAssertNil(store.periodChoice)
        XCTAssertEqual(store.activePeriod, .year, "Standard aus den Einstellungen")

        store.periodChoice = .month
        XCTAssertEqual(store.activePeriod, .month, "gewählt geht vor")

        store.configure(mode: .server, serverURL: "http://localhost:3000")
        XCTAssertNil(store.periodChoice, "anderer Speicherort: wieder der Standard")
        XCTAssertEqual(store.activePeriod, .all)
    }

    /// Die Ladenhüter-Wahl bleibt beim Tabwechsel erhalten und fällt erst bei einem anderen Speicherort zurück.
    @MainActor
    func testDeadDaysChoiceFollowsSettingsUntilChosenAndResetsOnConfigure() async {
        let repository = FakeRepository()
        repository.storedSettings = DashboardSettings(deadDays: 45)
        let store = ItemStore(repository: repository)
        await store.loadSettings()
        XCTAssertNil(store.deadDaysChoice)
        XCTAssertEqual(store.activeDeadDays, 45, "Standard aus den Einstellungen")

        store.deadDaysChoice = 90
        XCTAssertEqual(store.activeDeadDays, 90)

        store.configure(mode: .server, serverURL: "http://localhost:3000")
        XCTAssertNil(store.deadDaysChoice)
        XCTAssertEqual(store.activeDeadDays, 60)
    }
}

/// Achsen-Obergrenze des Punktdiagramms wie `niceCeil` in `public/analysis.js`.
final class SalesChartScaleTests: XCTestCase {
    func testNiceCeil() {
        XCTAssertEqual(SalesChartScale.niceCeil(1), 1)
        XCTAssertEqual(SalesChartScale.niceCeil(1.02), 1.2)
        XCTAssertEqual(SalesChartScale.niceCeil(81.6), 100)
        XCTAssertEqual(SalesChartScale.niceCeil(102), 120)
        XCTAssertEqual(SalesChartScale.niceCeil(250), 250)
        XCTAssertEqual(SalesChartScale.niceCeil(612), 800)
    }

    func testTopUsesTheLargerPriceAndTwoPercentHeadroom() {
        let sales = SalesFixture.stats().sales
        XCTAssertEqual(SalesChartScale.top(sales), 120, "größter Wert 100 (H) × 1,02")
        XCTAssertEqual(SalesChartScale.top([]), 1.2, "mindestens 1 × 1,02")
    }
}
