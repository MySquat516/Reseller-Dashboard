import SwiftUI

/// Verkäufe wie in der Webapp: Zeitraum, Kennzahlen, Diagramme, beste und schwächste Verkäufe und die Liste mit
/// Suche, Plattform-Filter, Sortierung und Summe. Gerechnet wird in der App (`SalesStats`), in beiden Speicherorten.
struct SalesView: View {
    @Environment(ItemStore.self) private var store
    /// Wechselt zur Artikelliste (Knopf bei leerem Bestand).
    var onShowItems: () -> Void = {}

    @State private var query = SalesQuery()
    @State private var path = NavigationPath()

    var body: some View {
        let stats = SalesStats(items: store.items, period: store.activePeriod)
        NavigationStack(path: $path) {
            Group {
                if store.items.isEmpty {
                    StatsEmptyState(systemImage: "eurosign.circle",
                                    description: "Sobald du Artikel verkaufst, stehen hier deine Verkäufe.",
                                    reload: reload, onShowItems: onShowItems)
                } else {
                    SalesContent(stats: stats, query: $query, reload: reload)
                }
            }
            .navigationTitle("Verkäufe")
            .searchable(text: $query.search, prompt: "Titel, Marke, Kategorie, Plattform")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu(stats.platforms) }
            }
            .navigationDestination(for: UUID.self) { id in
                if let item = store.items.first(where: { $0.id == id }) {
                    ItemDetailView(item: item) { path = NavigationPath() }
                } else {
                    ContentUnavailableView("Artikel nicht mehr vorhanden", systemImage: "shippingbox")
                }
            }
        }
        .onChange(of: stats.platforms) { _, platforms in
            query.dropUnknownPlatform(platforms)
        }
        // Suche und Sortierung bleiben beim Tabwechsel erhalten (`.task` läuft bei jedem Erscheinen); eine Plattform,
        // die es im Zeitraum oder Speicherort nicht mehr gibt, fällt über `dropUnknownPlatform` weg.
        .task(id: store.configurationID) {
            if store.items.isEmpty && !store.isLoading { await store.load() }
        }
    }

    private func reload() async {
        await store.load()
        await store.loadSettings()
    }

    private func filterMenu(_ platforms: [String]) -> some View {
        Menu {
            Picker("Plattform", selection: $query.platform) {
                Text("Alle Plattformen").tag(String?.none)
                ForEach(platforms, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.menu)
            Picker("Sortieren nach", selection: Binding(
                get: { query.sortKey },
                set: { if $0 != query.sortKey { query.sort(by: $0) } }
            )) {
                ForEach(SalesQuery.SortKey.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Reihenfolge", selection: $query.ascending) {
                Text(query.sortKey.startsAscending ? "Z → A" : "Absteigend").tag(false)
                Text(query.sortKey.startsAscending ? "A → Z" : "Aufsteigend").tag(true)
            }
            .pickerStyle(.menu)
        } label: {
            Label("Filter und Sortierung",
                  systemImage: query.platform == nil ? "line.3.horizontal.decrease.circle"
                                                     : "line.3.horizontal.decrease.circle.fill")
        }
    }
}

/// Inhalt unter der Suche. Eigene Ansicht, weil nur Kinder von `.searchable` sehen, ob gerade gesucht wird.
private struct SalesContent: View {
    @Environment(ItemStore.self) private var store
    @Environment(\.isSearching) private var isSearching
    let stats: SalesStats
    @Binding var query: SalesQuery
    var reload: () async -> Void
    @AppStorage("sales.group") private var grouping: SalesStats.Grouping = .platform

    var body: some View {
        let rows = query.apply(stats.sales)
        let searching = isSearching || !query.search.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollView {
            VStack(spacing: 16) {
                if let message = store.errorMessage {
                    ErrorBanner(message: message) { Task { await reload() } }
                }
                // Beim Suchen stehen die Treffer oben; Kennzahlen und Diagramme folgen ohnehin nur dem Zeitraum.
                if !searching {
                    PeriodPicker(from: stats.from)
                    keyFigures(stats.totals)
                    if !stats.sales.isEmpty {
                        DashboardCard(title: "Kumulierter Gewinn") { CumulativeChart(days: stats.cumulative) }
                        DashboardCard(title: "Einkauf und Verkauf je Artikel") {
                            PurchaseSaleChart(sales: stats.sales)
                            Text("Jeder Punkt ist ein Verkauf. Über der Linie wurde teurer verkauft als eingekauft, vor Gebühren und Versand.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        groupCard
                        rankCard("Beste Verkäufe", stats.best)
                        rankCard("Schwächste Verkäufe", stats.worst)
                    }
                }
                listCard(rows)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await reload() }
    }

    // MARK: Kennzahlen

    private func keyFigures(_ t: SalesStats.Totals) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            KPITile(title: "Verkäufe", value: "\(t.count)", detail: "im Zeitraum")
            KPITile(title: "Umsatz", value: t.revenue.eur, detail: "Kosten \(t.cost.eur) + Gebühren/Versand \(t.fees.eur)")
            KPITile(title: "Gewinn", value: t.profit.eur,
                    detail: t.revenue != 0 ? "Marge \((t.profit / t.revenue).percentText)" : nil, tint: signTint(t.profit))
            KPITile(title: "Ø Gewinn / Verkauf", value: t.count > 0 ? (t.profit / Double(t.count)).eur : "–",
                    tint: t.count > 0 ? signTint(t.profit) : .primary)
        }
    }

    // MARK: Gruppen, beste und schwächste

    private var groupCard: some View {
        DashboardCard {
            HStack {
                Text("Gewinn nach").font(.headline)
                Spacer()
                Picker("Gruppieren nach", selection: $grouping) {
                    ForEach(SalesStats.Grouping.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
            }
            HorizontalBars(rows: stats.groups(by: grouping).map { group in
                .init(label: group.name, value: group.profit, text: "\(group.profit.eur) (\(group.count))",
                      color: group.profit < 0 ? .bad : .good)
            })
        }
    }

    private func rankCard(_ title: String, _ sales: [SalesStats.Sale]) -> some View {
        DashboardCard(title: title) {
            if sales.isEmpty {
                Text("Noch keine Daten.").font(.footnote).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(sales) { SaleRow(sale: $0) }
                }
            }
        }
    }

    // MARK: Liste

    private func listCard(_ rows: [SalesStats.Sale]) -> some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 2) {
                Text("Alle Verkäufe").font(.headline)
                Text("\(salesText(rows.count)) · sortiert nach \(query.sortKey.label) \(query.ascending ? "↑" : "↓")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let platform = query.platform {
                HStack {
                    Label("Plattform: \(platform)", systemImage: "line.3.horizontal.decrease.circle.fill")
                    Spacer()
                    Button("Alle zeigen") { query.platform = nil }
                }
                .font(.footnote)
            }
            if stats.sales.isEmpty {
                Text("Keine Verkäufe im gewählten Zeitraum.").font(.footnote).foregroundStyle(.secondary)
            } else if rows.isEmpty {
                Text("Keine Treffer für diese Suche.").font(.footnote).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(rows) { sale in
                        SaleRow(sale: sale)
                        if sale.id != rows.last?.id { Divider() }
                    }
                }
                Divider()
                summary(SalesSummary(rows))
            }
        }
    }

    private func summary(_ sum: SalesSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Summe (\(salesText(sum.count)))").font(.subheadline.weight(.semibold))
                Spacer()
                Text(sum.profit.eur).monospacedDigit().bold().foregroundStyle(signTint(sum.profit))
            }
            Text("Einkauf \(sum.purchase.eur) · Verkauf \(sum.revenue.eur) · Kosten \(sum.costs.eur)")
            Text("Marge \(sum.margin?.percentText ?? "–") · Ø Tage \(sum.avgStandtime.map(dayText) ?? "–")")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private func dayText(_ days: Double) -> String {
        days.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE")))
    }
}

/// Ein Verkauf: Titel, darunter Datum · Plattform · VK, rechts der Gewinn. Antippen öffnet den Artikel.
private struct SaleRow: View {
    let sale: SalesStats.Sale

    var body: some View {
        NavigationLink(value: sale.id) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sale.title).lineLimit(1)
                    Text([DateCoding.displayText(sale.soldDate) ?? sale.soldDate,
                          sale.platform.isEmpty ? nil : sale.platform,
                          "VK \(sale.soldPrice.eur)"].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(sale.profit.eur).monospacedDigit().foregroundStyle(signTint(sale.profit))
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
