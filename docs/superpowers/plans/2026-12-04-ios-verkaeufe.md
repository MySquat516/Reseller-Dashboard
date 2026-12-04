# iOS Verkäufe – Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tab „Verkäufe“ in der iOS-App mit denselben Inhalten und Zahlen wie die Verkäufe-Ansicht der Webapp, in beiden Speicherorten.

**Architecture:** Ein reiner Wert `SalesStats` rechnet aus `store.items` wie `GET /api/sales` und `public/analysis.js`; `SalesQuery` filtert und sortiert die Liste wie `public/sales.js`. Der Zeitraum liegt künftig im `ItemStore`, damit Dashboard und Verkäufe ihn teilen. `SalesView` zeigt alles mit Swift Charts und den Komponenten aus `DashboardComponents.swift`.

**Tech Stack:** SwiftUI (iOS 17), Swift Charts, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-04-ios-verkaeufe-design.md`

## Global Constraints

- Zahlen identisch zur Webapp bei gleichem Zeitraum und gleichen Daten; Regeln aus `server.js` (`saleRow`, `/api/sales`) und `public/analysis.js`.
- Texte deutsch, Wortlaut der Webapp: „Keine Verkäufe im gewählten Zeitraum.“, „Keine Treffer für diese Suche.“, „Ohne Angabe“, „Weitere (N)“, „Summe (N Verkäufe)“ (über `salesText`).
- Bestehende Regeln wiederverwenden: `Item.countsAsSale`, `DashboardStats.soldDay`, `DashboardStats.profit`, `Day.periodStart`, `Day.diff`.
- Build/Test wie gehabt (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, DerivedData im Scratchpad, Tests auf dem iPhone `00008140-00110D821A52801C`).
- Commits deutsch, mit dem Attributions-Footer der Sitzung.

## Review Focus

1. Verkaufspreis 0 → Marge leer („–“), Sortierung nach Marge legt solche Verkäufe ans Ende (absteigend) → Test in Task 1/2.
2. Gewählte Plattform kommt im neuen Zeitraum nicht mehr vor → Filter springt auf „Alle“ (wie `fillPlatformFilter`) → Task 4, `SalesQuery.dropUnknownPlatform(_:)` mit Test in Task 2.
3. Gleicher Gewinn bei mehreren Verkäufen → beste/schwächste stabil in Listenreihenfolge, keiner doppelt, auch bei weniger als zehn Verkäufen → Test in Task 1.
4. Wechsel des Speicherorts → gewählter Zeitraum fällt auf den Standard zurück → Test in Task 3.
5. Verkauf ohne „Verkauft am“ → Verkaufstag = Anlegetag, erscheint im richtigen Zeitraum und im kumulierten Verlauf → Test in Task 1.

---

### Task 1: `SalesStats` (Rechnung)

**Files:**
- Create: `ios/ResellerApp/Models/SalesStats.swift`
- Modify: `ios/ResellerApp/Models/DashboardStats.swift` (`nonEmpty` von `private` auf `static func` intern)
- Test: `ios/ResellerAppTests/SalesTests.swift` (`SalesStatsTests`, Fixture-Helfer `item(…)` und Kalender wie in `DashboardStatsTests`, „jetzt“ = 31.03.2026)

**Interfaces – Produces:**
```swift
struct SalesStats: Equatable {
    struct Sale: Equatable, Identifiable {
        let id: UUID; let title: String
        let brand: String; let category: String; let platform: String   // leer = ""
        let purchasePrice: Double; let soldPrice: Double
        let costs: Double            // Gebühren + Versand
        let profit: Double; let margin: Double?   // nil bei Verkaufspreis 0
        let soldDate: String         // DashboardStats.soldDay
        let standtime: Int?          // listedDate…soldDate, nur ≥ 0, beide gesetzt
        let createdAt: String
    }
    struct Totals: Equatable { var count = 0; var revenue = 0.0; var cost = 0.0; var fees = 0.0; var profit = 0.0 }
    struct CumulativeDay: Equatable, Identifiable { let day: String; let count: Int; let profit: Double; let total: Double; var id: String { day } }
    enum Grouping: String, CaseIterable, Identifiable { case platform, category, brand; var label: String }  // Plattform/Kategorie/Marke
    static let noValue = "Ohne Angabe"

    let period: StatsPeriod; let from: String?
    let sales: [Sale]            // Verkaufstag absteigend, dann createdAt absteigend, dann Titel
    let totals: Totals
    let cumulative: [CumulativeDay] // Tage aufsteigend, profit/total auf Cent gerundet
    let best: [Sale]; let worst: [Sale]
    let platforms: [String]      // nicht leer, eindeutig, deutsch sortiert
    init(items: [Item], period: StatsPeriod, now: Date = Date(), calendar: Calendar = .current)
    func groups(by: Grouping) -> [DashboardStats.Group]
}
```

- [ ] **Step 1: Tests schreiben** – Fixture: A (Vinted, EK 10, VK 30, Geb. 2, Vers. 3, online 01.03., verkauft 11.03.), B (eBay, EK 20, VK 15, online 20.03., verkauft 20.03.), C (Vinted, EK 5, VK 5, verkauft 27.02.), D (verkauft ohne VK), E (Lager), H (Vinted, EK 40, VK 100, verkauft 24.12.2025), I (VK 0, EK 3, ohne Verkaufsdatum, angelegt 2026-03-15), J (EK 10, VK 20, online 10.03., verkauft 05.03. → negative Standzeit).
  - `testSalesAndTotalsLikeTheServer`: `.all` → 6 Verkäufe (ohne D, E); totals revenue 170, cost 88, fees 5, profit 77.
  - `testSaleRow`: A → costs 5, profit 20, margin 20/30, standtime 10; I → margin nil, soldDate "2026-03-15"; J → standtime nil.
  - `testOrderNewestFirstWithTieBreak`: zwei Verkäufe am selben Tag → späteres `createdAt` zuerst; gleiches `createdAt` → Titel aufsteigend.
  - `testPeriodFiltersBySoldDay`: `.month` → A, B, I, J (I über den Anlegetag); `.year` ohne H; `from` = "2026-03-01" bzw. nil bei `.all`.
  - `testCumulative`: zwei Verkäufe am selben Tag ergeben einen Tag mit count 2; `total` aufsummiert; Rundung 0.1 + 0.2 → 0.3.
  - `testBestAndWorstDoNotOverlap`: 6 Verkäufe → best H, A, J, C, I; worst nur B; bei 12 Verkäufen je 5, keine ID doppelt; Gleichstand behält Listenreihenfolge.
  - `testGroupsWithOthersAndPlaceholder`: leere Plattform → „Ohne Angabe“; 9 Plattformen → 8 Einträge, letzter „Weitere (2)“ mit summierten count/revenue/profit; 8 Plattformen → keine „Weitere“; Gleichstand nach Name.
  - `testPlatforms`: eindeutig, ohne leere, „eBay“ vor „Vinted“, Umlaute deutsch sortiert („Ärmel“ vor „Bluse“).
- [ ] **Step 2: Tests laufen lassen** – Build schlägt fehl („cannot find 'SalesStats'“).
- [ ] **Step 3: `SalesStats` implementieren** – Gruppen wie `groupRows` in `analysis.js`: sortiert nach Gewinn absteigend, bei Gleichstand `name.compare(other, locale: Locale(identifier: "de_DE"))`; bei mehr als 8 Gruppen die ersten 7 plus „Weitere (Rest)“; profit/revenue auf Cent gerundet. Best/worst wie `renderSales`: stabil nach Gewinn absteigend sortieren, erste 5; worst = umgekehrt, ohne best-IDs, erste 5.
- [ ] **Step 4: Tests auf dem iPhone** – alle grün.
- [ ] **Step 5: Commit** „iOS: Verkäufe berechnen wie /api/sales“.

### Task 2: `SalesQuery` (Suche, Filter, Sortierung, Summe)

**Files:**
- Create: `ios/ResellerApp/Models/SalesQuery.swift`
- Test: `ios/ResellerAppTests/SalesTests.swift` (`SalesQueryTests`)

**Interfaces – Consumes:** `SalesStats.Sale`. **Produces:**
```swift
struct SalesQuery: Equatable {
    enum SortKey: String, CaseIterable, Identifiable {
        case soldDate, title, platform, purchasePrice, soldPrice, costs, profit, margin, standtime
        var label: String          // Datum, Titel, Plattform, Einkauf, Verkauf, Kosten, Gewinn, Marge, Tage
        var startsAscending: Bool  // true nur für title, platform
    }
    var search = ""; var platform: String?; var sortKey: SortKey = .soldDate; var ascending = false
    mutating func sort(by key: SortKey)                 // gleiche Spalte: Richtung umdrehen; neue: startsAscending
    mutating func dropUnknownPlatform(_ platforms: [String])
    func apply(_ sales: [SalesStats.Sale]) -> [SalesStats.Sale]
}
struct SalesSummary: Equatable {
    let count: Int; let purchase: Double; let revenue: Double; let costs: Double; let profit: Double
    let margin: Double?; let avgStandtime: Double?
    init(_ sales: [SalesStats.Sale])
}
```

- [ ] **Step 1: Tests schreiben**
  - `testSearchInTitleBrandCategoryPlatform`: „levis“ findet über Marke, „VINTED“ über Plattform, Leerzeichen drumherum egal; Beschreibung wird nicht durchsucht.
  - `testPlatformFilterIsExact`: „Vinted“ findet nicht „Vinted Pro“.
  - `testSortDirectionRules`: `sort(by: .profit)` → absteigend; erneut → aufsteigend; `sort(by: .title)` → aufsteigend.
  - `testSortValuesLikeTheWebapp`: Marge nil liegt absteigend hinten; Standzeit nil wie −1; Titel ohne Groß/Klein; Gleichstand behält die Eingangsreihenfolge, auch aufsteigend.
  - `testDropUnknownPlatform`: „eBay“ bei Plattformen ["Vinted"] → nil; „Vinted“ bleibt.
  - `testSummary`: Summen; margin = profit/revenue, nil bei revenue 0; avgStandtime nur über Verkäufe mit Standzeit, nil wenn keiner.
- [ ] **Step 2: Tests laufen lassen** – Build schlägt fehl.
- [ ] **Step 3: Implementieren** – Sortierwerte wie `SALES_COLS[].v` in `sales.js` (Text kleingeschrieben mit `<`, margin nil = −∞, standtime nil = −1); stabil über den Eingangsindex, die Richtung gilt nur für den Wertvergleich.
- [ ] **Step 4: Tests auf dem iPhone** – alle grün.
- [ ] **Step 5: Commit** „iOS: Verkäufe filtern und sortieren“.

### Task 3: Gemeinsamer Zeitraum im `ItemStore`

**Files:**
- Modify: `ios/ResellerApp/Services/ItemStore.swift`, `ios/ResellerApp/Views/DashboardView.swift`
- Test: `ios/ResellerAppTests/SalesTests.swift` (`SharedPeriodTests`)

**Interfaces – Produces:** `ItemStore.periodChoice: StatsPeriod?` (`nil` = Standard), `ItemStore.activePeriod: StatsPeriod { periodChoice ?? settings.defaultPeriod }`; `configure` setzt `periodChoice = nil`. `DashboardView` nutzt beides statt `@State period` (die Zeile `period = nil` in `.task(id:)` entfällt, `deadDays` bleibt lokal).

- [ ] **Step 1: Test** `testPeriodFollowsSettingsUntilChosenAndResetsOnConfigure`: `ItemStore(repository:)` mit `FakeRepository`, dessen `storedSettings = DashboardSettings(defaultPeriod: .year)` → nach `loadSettings` `activePeriod == .year`; `periodChoice = .month` → `.month`; `configure(mode: .server, serverURL: "http://localhost:3000")` → `periodChoice == nil`.
- [ ] **Step 2: Test laufen lassen** – Build schlägt fehl.
- [ ] **Step 3: Implementieren.**
- [ ] **Step 4: Alle Tests auf dem iPhone** – grün, Dashboard-Tests unverändert grün.
- [ ] **Step 5: Commit** „iOS: Zeitraum für Dashboard und Verkäufe gemeinsam“.

### Task 4: `SalesView` und Tab

**Files:**
- Create: `ios/ResellerApp/Views/SalesView.swift` (Ansicht, Liste, Summe), `ios/ResellerApp/Views/SalesCharts.swift` (`CumulativeChart`, `PurchaseSaleChart`, Gruppen-Karte)
- Modify: `ios/ResellerApp/Views/RootView.swift` (Tab `.sales` zwischen Dashboard und Einstellungen, `Label("Verkäufe", systemImage: "eurosign.circle")`), `ios/ResellerApp/Views/DashboardView.swift` (leerer Zustand und Zeitraum-Wahl als wiederverwendbare Bausteine herausziehen, falls nötig), `ios/README.md` (Stand, Testliste), Spec-Status.

**Interfaces – Consumes:** `SalesStats`, `SalesQuery`, `SalesSummary`, `store.activePeriod`/`periodChoice`, `KPITile`, `DashboardCard`, `HorizontalBars`, `ErrorBanner`, `signTint`, `salesText`, `ItemDetailView`.

- [ ] **Step 1: Ansicht bauen** nach Spec-Abschnitt „Aufbau“ (Reihenfolge 1–7, Texte wie dort). Details:
  - `.searchable(text:)` wie `ItemsView`; solange `isSearching` oder Suchtext nicht leer: nur Liste mit Summe.
  - Toolbar-Menü (wie `ItemsView.filterMenu`): Picker „Plattform“ (Alle + `stats.platforms`), Picker „Sortieren nach“ (`SortKey.allCases`, Auswahl ruft `sort(by:)`), Picker „Reihenfolge“ (aufsteigend/absteigend). `.onChange(of: stats.platforms)` → `dropUnknownPlatform`.
  - Gruppierung per `@AppStorage("sales.group")`, Menü-Picker in der Kartenkopfzeile „Gewinn nach“.
  - Kumuliert: `LineMark` über `Day.dayNumber` bzw. Datum, `RuleMark(y: 0)` betont; Punktdiagramm: `PointMark` mit `.symbol(.circle)`/`.symbol(.triangle)`, `LineMark` gestrichelt 0…top, Achsen bis `niceCeil(max × 1,02)` (Stufen 1, 1,2, 1,5, 2, 2,5, 3, 4, 5, 6, 8, 10 × 10ⁿ wie `analysis.js`); Bedienungshilfe-Labels wie `describe(…)`.
  - Zeilen: `NavigationLink(value: sale.id)` → `ItemDetailView` wie im Dashboard.
  - Leer/Laden/Fehler/Aktualisieren wie `DashboardView`.
- [ ] **Step 2: Build für Tests** – `** TEST BUILD SUCCEEDED **`.
- [ ] **Step 3: Alle Tests auf dem iPhone** – grün.
- [ ] **Step 4: Debug-App auf dem iPhone installieren und starten**; Zahlen mit der Webapp vergleichen (gleicher Zeitraum).
- [ ] **Step 5: README-Stand, Spec-Status („umgesetzt am … (PR #N)“), Commit** „iOS: Verkäufe-Tab“, Push, PR gegen `main`.
