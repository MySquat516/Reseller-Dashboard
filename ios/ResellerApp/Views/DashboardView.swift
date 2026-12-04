import Charts
import SwiftUI

/// Dashboard wie in der Webapp, für das iPhone untereinander: Monatskarte, Zeitraum, Kennzahlen, Diagramme,
/// Marken und Ladenhüter. Gerechnet wird in der App (`DashboardStats`), in beiden Speicherorten gleich.
struct DashboardView: View {
    @Environment(ItemStore.self) private var store
    /// Wechselt zur Artikelliste (Knopf bei leerem Bestand).
    var onShowItems: () -> Void = {}

    /// Ladenhüter-Grenze gilt wie in der Webapp nur bis zum nächsten Start; `nil` = Einstellung.
    /// Der Zeitraum liegt im Store, weil die Verkäufe ihn mitbenutzen.
    @State private var deadDays: Int?
    @State private var path = NavigationPath()
    @AppStorage("dashboard.moreFigures") private var showMore = false

    private enum Route: Hashable {
        case months
    }

    private var activePeriod: StatsPeriod { store.activePeriod }
    private var activeDeadDays: Int { deadDays ?? store.settings.deadDays }

    private var stats: DashboardStats {
        DashboardStats(items: store.items, period: activePeriod, deadDays: activeDeadDays)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.items.isEmpty {
                    emptyState
                } else {
                    content(stats)
                }
            }
            .navigationTitle("Dashboard")
            .navigationDestination(for: UUID.self) { id in
                if let item = store.items.first(where: { $0.id == id }) {
                    ItemDetailView(item: item) { path = NavigationPath() }
                } else {
                    ContentUnavailableView("Artikel nicht mehr vorhanden", systemImage: "shippingbox")
                }
            }
            .navigationDestination(for: Route.self) { _ in
                MonthTableView(months: stats.monthly, period: activePeriod)
            }
        }
        .task(id: store.configurationID) {
            // Anderer Speicherort: Grenze wieder aus dessen Einstellungen (den Zeitraum setzt der Store zurück).
            deadDays = nil
            if store.items.isEmpty && !store.isLoading { await store.load() }
        }
    }

    // MARK: Leer, Laden, Fehler

    @ViewBuilder private var emptyState: some View {
        if store.isLoading {
            ProgressView("Lade …")
        } else if let message = store.errorMessage {
            ContentUnavailableView {
                Label("Keine Daten", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Erneut") { Task { await reload() } }
            }
        } else {
            ContentUnavailableView {
                Label("Noch keine Artikel", systemImage: "chart.bar")
            } description: {
                Text("Sobald du Artikel anlegst, stehen hier Umsatz, Gewinn und Bestand.")
            } actions: {
                Button("Zur Artikelliste", action: onShowItems)
            }
        }
    }

    private func reload() async {
        await store.load()
        await store.loadSettings()
    }

    // MARK: Inhalt

    private func content(_ stats: DashboardStats) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if let message = store.errorMessage {
                    ErrorBanner(message: message) { Task { await reload() } }
                }
                MonthCard(month: stats.thisMonth, goal: store.settings.monthlyGoal)
                periodPicker(stats)
                keyFigures(stats.totals)
                if stats.totals.openPayments > 0 {
                    openPaymentsNote(stats.totals.openPayments)
                }
                moreFigures(stats.totals)
                monthlyCard(stats)
                groupCards(stats)
                brandCard(stats.byBrand)
                deadStockCard(stats)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await reload() }
    }

    private func periodPicker(_ stats: DashboardStats) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Zeitraum", selection: Binding(get: { store.activePeriod }, set: { store.periodChoice = $0 })) {
                ForEach(StatsPeriod.allCases) { Text($0.shortLabel).tag($0) }
            }
            .pickerStyle(.segmented)
            Text((stats.from.flatMap { DateCoding.displayText($0) }.map { "Zeitraum: seit \($0). " } ?? "Zeitraum: alle Verkäufe. ")
                 + "Lagerwert, Bestand und Ladenhüter zeigen immer den aktuellen Stand.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func keyFigures(_ t: DashboardStats.Totals) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            KPITile(title: "Gewinn", value: t.profit.eur, detail: "\(t.sold) verkauft", tint: signTint(t.profit))
            KPITile(title: "Umsatz", value: t.revenue.eur, detail: "Kosten \(t.cost.eur) + Gebühren \(t.fees.eur)")
            KPITile(title: "Marge", value: t.margin.percentText, detail: "ROI \(t.roi.percentText)")
            KPITile(title: "Lagerwert", value: t.stockValue.eur, detail: "\(t.unsold) unverkauft, aktuell")
        }
    }

    /// Offene Zahlungen sind eine Aufgabe, keine Statistik: als Hinweis, nur wenn es welche gibt.
    private func openPaymentsNote(_ amount: Double) -> some View {
        Label {
            Text("**\(amount.eur)** offene Zahlungen: verkauft, aber noch nicht bezahlt (alle Zeiträume)")
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
        }
        .font(.footnote)
        .foregroundStyle(Color.warn)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private func moreFigures(_ t: DashboardStats.Totals) -> some View {
        DisclosureGroup(isExpanded: $showMore) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                KPITile(title: "Ø Gewinn / Artikel", value: t.avgProfit.eur, tint: signTint(t.avgProfit))
                KPITile(title: "Ø Verkaufspreis", value: t.avgSalePrice.eurOrDash)
                KPITile(title: "Ø Standzeit", value: t.avgStandtime.map { "\(dayText($0)) Tage" } ?? "–",
                        detail: "online → verkauft")
                KPITile(title: "Ø Preisabschlag", value: t.avgPriceDiff.eurOrDash,
                        detail: "Verkauf vs. Einstellpreis", tint: signTint(t.avgPriceDiff))
                KPITile(title: "Trefferquote", value: t.hitRate?.percentText ?? "–",
                        detail: "\(t.winners) mit Gewinn, \(t.losers) mit Verlust, \(t.sold - t.winners - t.losers) ±0")
                KPITile(title: "Ø Gewinn je Gewinn-Verkauf", value: t.avgWin.eurOrDash,
                        detail: "nur Verkäufe über Einkauf + Kosten", tint: signTint(t.avgWin))
                KPITile(title: "Ø Verlust je Verlust-Verkauf", value: t.avgLoss.eurOrDash,
                        detail: "nur Verkäufe unter Einkauf + Kosten", tint: signTint(t.avgLoss))
                KPITile(title: "Gewinn pro Standtag", value: t.profitPerStandDay.eurOrDash,
                        detail: "Gewinn ÷ Tage online (mind. 1 Tag je Artikel)", tint: signTint(t.profitPerStandDay))
                KPITile(title: "Erwarteter Gewinn offen", value: t.openExpectedProfit.eur,
                        detail: "bei Verkauf zum Einstellpreis, \(t.openPricedCount) Artikel"
                            + (t.openUnpricedCount > 0 ? ", \(t.openUnpricedCount) ohne Einstellpreis" : ""),
                        tint: signTint(t.openExpectedProfit))
                if t.openPayments == 0 {
                    KPITile(title: "Offene Zahlungen", value: 0.0.eur, detail: "verkauft, noch nicht bezahlt, alle Zeiträume")
                }
            }
            .padding(.top, 8)
        } label: {
            Text(showMore ? "Weniger Kennzahlen" : "Mehr Kennzahlen").font(.subheadline.weight(.medium))
        }
    }

    private func dayText(_ days: Double) -> String {
        days.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE")))
    }

    // MARK: Diagramme

    private func monthlyCard(_ stats: DashboardStats) -> some View {
        DashboardCard(title: "Umsatz & Gewinn pro Monat") {
            if stats.totals.sold == 0 {
                Text("Keine Verkäufe in diesem Zeitraum.").font(.footnote).foregroundStyle(.secondary)
            } else {
                MonthlyChart(months: stats.monthly)
            }
            NavigationLink(value: Route.months) {
                HStack {
                    Text("Monatsübersicht")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    @ViewBuilder private func groupCards(_ stats: DashboardStats) -> some View {
        let empty = Text("Keine Verkäufe in diesem Zeitraum.").font(.footnote).foregroundStyle(.secondary)

        DashboardCard(title: "Gewinn nach Plattform") {
            if stats.byPlatform.isEmpty { empty } else {
                HorizontalBars(rows: stats.byPlatform.map {
                    .init(label: $0.name, value: $0.profit, text: "\($0.profit.eur) (\($0.count))",
                          color: $0.profit < 0 ? .bad : .good)
                })
            }
        }
        DashboardCard(title: "Marge nach Kategorie") {
            if stats.byCategory.isEmpty { empty } else {
                HorizontalBars(rows: stats.byCategory.map {
                    .init(label: $0.name, value: $0.margin, text: $0.margin.percentText,
                          color: $0.margin < 0 ? .bad : .good)
                })
            }
        }
        DashboardCard(title: "Zahlungsarten") {
            if stats.byPayment.isEmpty { empty } else {
                HorizontalBars(rows: stats.byPayment.map {
                    .init(label: $0.name, value: Double($0.count), text: "\(salesText($0.count)) · \($0.revenue.eur)")
                })
            }
        }
        DashboardCard(title: "Bestand nach Status") {
            HorizontalBars(rows: stats.byStatus.map {
                .init(label: $0.status.label, value: Double($0.count), text: "\($0.count)", color: $0.status.color)
            })
        }
    }

    private func brandCard(_ brands: [DashboardStats.Group]) -> some View {
        DashboardCard(title: "Marken-Ranking") {
            if brands.isEmpty {
                Text("Keine Verkäufe in diesem Zeitraum.").font(.footnote).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(brands.prefix(10).enumerated()), id: \.element.id) { index, brand in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(brand.name)
                                Text("\(salesText(brand.count)) · Marge \(brand.margin.percentText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(brand.profit.eur).monospacedDigit().foregroundStyle(signTint(brand.profit))
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if brands.count > 10 {
                        Text("und \(brands.count - 10) weitere")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: Ladenhüter

    private func deadStockCard(_ stats: DashboardStats) -> some View {
        DashboardCard {
            HStack {
                Text("Ladenhüter").font(.headline)
                Spacer()
                Picker("Ladenhüter ab", selection: Binding(get: { activeDeadDays }, set: { deadDays = $0 })) {
                    ForEach(deadDayOptions, id: \.self) { Text("ab \($0) Tagen").tag($0) }
                }
                .pickerStyle(.menu)
            }
            Text(stats.deadTotal == 0
                 ? "Kein unverkaufter Artikel liegt \(stats.deadDays) Tage oder länger."
                 : "\(stats.deadTotal) Artikel · \(stats.deadCapital.eur) Einkaufswert gebunden")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(stats.deadStock) { item in
                NavigationLink(value: item.id) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(1)
                            Text(item.status.label).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(item.days) Tage").monospacedDigit()
                            Text(item.purchasePrice.eur).font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if stats.deadTotal > stats.deadStock.count {
                Text("Die \(stats.deadStock.count) ältesten von \(stats.deadTotal).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 30, 60 und 90 Tage, dazu der eigene Wert aus den Einstellungen.
    private var deadDayOptions: [Int] {
        Array(Set([30, 60, 90, store.settings.deadDays, activeDeadDays])).sorted()
    }
}

/// Umsatz und Gewinn pro Monat als Balken. Bei mehr als 12 Monaten seitlich scrollbar, beginnend beim neuesten.
struct MonthlyChart: View {
    let months: [DashboardStats.Month]

    var body: some View {
        Chart {
            ForEach(months) { month in
                BarMark(x: .value("Monat", MonthText.short(month.month)), y: .value("Betrag", month.revenue))
                    .foregroundStyle(by: .value("Reihe", "Umsatz"))
                    .position(by: .value("Reihe", "Umsatz"))
                BarMark(x: .value("Monat", MonthText.short(month.month)), y: .value("Betrag", month.profit))
                    .foregroundStyle(by: .value("Reihe", "Gewinn"))
                    .position(by: .value("Reihe", "Gewinn"))
            }
        }
        .chartForegroundStyleScale(["Umsatz": Color.secondary.opacity(0.55), "Gewinn": Color.good])
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(amount.eurRounded) }
                }
            }
        }
        .chartLegend(position: .top, alignment: .leading)
        .modifier(ScrollIfLong(months: months))
        .frame(height: 220)
        .accessibilityLabel("Balkendiagramm Umsatz und Gewinn pro Monat")
    }

    private struct ScrollIfLong: ViewModifier {
        let months: [DashboardStats.Month]

        func body(content: Content) -> some View {
            if months.count > 12, let last = months.last {
                content
                    .chartScrollableAxes(.horizontal)
                    .chartXVisibleDomain(length: 12)
                    .chartScrollPosition(initialX: MonthText.short(last.month))
            } else {
                content
            }
        }
    }
}

/// Monatsübersicht: Verkäufe, Umsatz, Kosten, Gewinn und Marge je Monat, neueste zuerst, mit Summe.
struct MonthTableView: View {
    let months: [DashboardStats.Month]
    let period: StatsPeriod

    var body: some View {
        let total = months.reduce(into: DashboardStats.Month(month: "Summe")) { sum, month in
            sum.count += month.count
            sum.revenue += month.revenue
            sum.cost += month.cost
            sum.fees += month.fees
            sum.profit += month.profit
        }
        List {
            Section {
                ForEach(months.reversed()) { month in
                    row(title: MonthText.long(month.month), month)
                }
            } header: {
                Text(period.label)
            }
            Section {
                row(title: "Summe", total)
            }
        }
        .navigationTitle("Monatsübersicht")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(title: String, _ month: DashboardStats.Month) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.body.weight(title == "Summe" ? .semibold : .regular))
                Spacer()
                Text(month.profit.eur).monospacedDigit().bold().foregroundStyle(signTint(month.profit))
            }
            Text("\(salesText(month.count)) · Umsatz \(month.revenue.eur) · Kosten \((month.cost + month.fees).eur)"
                 + " · Marge \(month.revenue != 0 ? (month.profit / month.revenue).percentText : "–")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
