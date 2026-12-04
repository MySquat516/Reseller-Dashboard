import Charts
import SwiftUI

/// Weiße bzw. dunkle Karte auf grauem Grund, wie die Karten der Webapp.
struct DashboardCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(.headline)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Eine Kennzahl: Titel, großer Wert, kleine Erklärung.
struct KPITile: View {
    let title: String
    let value: String
    var detail: String?
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Grün für Gewinn, Rot für Verlust, sonst normal.
func signTint(_ value: Double?) -> Color {
    guard let value else { return .primary }
    return value > 0 ? .good : value < 0 ? .bad : .primary
}

/// Der laufende Monat: Gewinn, Vergleich mit dem Vormonat bis zum gleichen Tag, Monatsziel.
struct MonthCard: View {
    let month: DashboardStats.ThisMonth
    let goal: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Gewinn im \(MonthText.long(month.month))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(month.sums.profit.eur)
                    .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                    .foregroundStyle(month.sums.profit < 0 ? Color.bad : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("\(salesText(month.sums.count)) · Umsatz \(month.sums.revenue.eur)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 2) {
                comparison
                Text("\(MonthText.long(month.previousMonth)) gesamt: \(month.previousFull.profit.eur) · \(salesText(month.previousFull.count))")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .accessibilityElement(children: .combine)

            if let goal, goal > 0 {
                goalView(goal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var comparison: some View {
        if month.previousFull.count == 0 {
            Text("Kein Vergleich möglich, im Vormonat gab es keine Verkäufe.")
                .foregroundStyle(.secondary)
        } else {
            let previous = month.previousToDate.profit
            let delta = month.sums.profit - previous
            let arrow = delta > 0 ? "▲" : delta < 0 ? "▼" : "●"
            let percent = previous > 0 ? " (\(delta >= 0 ? "+" : "−")\((abs(delta) / previous).percentText))" : ""
            (Text("\(arrow) \(delta.eurSigned)\(percent)").bold().foregroundStyle(signTint(delta))
                + Text(" gegenüber 1.–\(month.cutoffDay). \(MonthText.name(month.previousMonth))").foregroundStyle(.secondary))
        }
    }

    private func goalView(_ goal: Double) -> some View {
        let profit = max(0, month.sums.profit)
        let share = profit / goal
        let reached = share >= 1
        let status = reached
            ? "✓ erreicht" + (month.sums.profit > goal ? " (+\((month.sums.profit - goal).eur))" : "")
            : "\(share.percentText) · noch \((goal - profit).eur)"
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Monatsziel \(goal.eur)")
                Spacer()
                Text(status).foregroundStyle(reached ? Color.good : .secondary)
            }
            .font(.footnote)
            ProgressView(value: min(1, share))
                .tint(reached ? Color.good : Color.accentColor)
                .accessibilityLabel("Fortschritt Monatsziel")
                .accessibilityValue(share.percentText)
        }
    }
}

/// Waagerechte Balken mit Beschriftung, z. B. Gewinn nach Plattform. Negative Werte zeigen nach links.
struct HorizontalBars: View {
    struct Row: Identifiable {
        let label: String
        let value: Double
        /// Text neben dem Balken
        let text: String
        var color: Color = .secondary
        var id: String { label }
    }

    let rows: [Row]
    /// Wie viele Zeilen höchstens; der Rest wird als „und N weitere“ genannt.
    var limit = 10

    var body: some View {
        let shown = Array(rows.prefix(limit))
        VStack(alignment: .leading, spacing: 6) {
            Chart(shown) { row in
                BarMark(x: .value("Wert", row.value), y: .value("Name", row.label))
                    .foregroundStyle(row.color)
                    .annotation(position: row.value < 0 ? .leading : .trailing, spacing: 4) {
                        Text(row.text)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(row.label)
                    .accessibilityValue(row.text)
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: domain(shown))
            .chartYAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                }
            }
            .frame(height: CGFloat(shown.count) * 30 + 8)

            if rows.count > shown.count {
                Text("und \(rows.count - shown.count) weitere")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Platz links und rechts für die Beschriftung neben den Balken.
    private func domain(_ rows: [Row]) -> ClosedRange<Double> {
        let high = max(0, rows.map(\.value).max() ?? 0)
        let low = min(0, rows.map(\.value).min() ?? 0)
        let span = max(high - low, 1)
        let lower = low < 0 ? low - span * 0.45 : 0
        let upper = high > 0 ? high + span * 0.45 : (low < 0 ? 0 : 1)
        return lower...upper
    }
}

/// Rote Leiste mit Meldung und „Erneut“, z. B. wenn der Server nicht erreichbar ist.
struct ErrorBanner: View {
    let message: String
    var retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message).font(.footnote)
            Spacer(minLength: 0)
            Button("Erneut", action: retry)
                .font(.footnote.bold())
                .buttonStyle(.plain)
                .underline()
        }
        .padding(10)
        .foregroundStyle(.white)
        .background(Color.red.opacity(0.9))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// Zeitraum-Wahl für Dashboard und Verkäufe. Beide teilen den Zeitraum im Store, wie in der Webapp.
struct PeriodPicker: View {
    @Environment(ItemStore.self) private var store
    /// Erster Tag des Zeitraums, `nil` bei „Alles“.
    let from: String?
    /// Zusatz hinter dem Zeitraum-Hinweis.
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Zeitraum", selection: Binding(get: { store.activePeriod }, set: { store.periodChoice = $0 })) {
                ForEach(StatsPeriod.allCases) { Text($0.shortLabel).tag($0) }
            }
            .pickerStyle(.segmented)
            Text([from.flatMap { DateCoding.displayText($0) }.map { "Zeitraum: seit \($0)." } ?? "Zeitraum: alle Verkäufe.",
                  note].compactMap { $0 }.joined(separator: " "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Leerer Zustand von Dashboard und Verkäufe: lädt, Fehler, oder noch keine Artikel.
struct StatsEmptyState: View {
    @Environment(ItemStore.self) private var store
    let systemImage: String
    let description: String
    var reload: () async -> Void
    /// Wechselt zur Artikelliste.
    var onShowItems: () -> Void

    var body: some View {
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
                Label("Noch keine Artikel", systemImage: systemImage)
            } description: {
                Text(description)
            } actions: {
                Button("Zur Artikelliste", action: onShowItems)
            }
        }
    }
}
