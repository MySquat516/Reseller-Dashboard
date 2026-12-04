import Charts
import SwiftUI

/// Achsen des Punktdiagramms: beide enden am selben „runden“ Wert, wie `niceCeil` in `public/analysis.js`.
enum SalesChartScale {
    /// Nächste runde Obergrenze: 1, 1,2, 1,5, 2, 2,5, 3, 4, 5, 6, 8 × 10ⁿ.
    static func niceCeil(_ value: Double) -> Double {
        let power = pow(10, floor(log10(value)))
        let step = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].first { $0 * power >= value } ?? 10
        return step * power
    }

    /// Obergrenze für Einkaufs- und Verkaufspreise, mit 2 % Luft.
    static func top(_ sales: [SalesStats.Sale]) -> Double {
        let largest = sales.map { max($0.purchasePrice, $0.soldPrice) }.max() ?? 0
        return niceCeil(max(1, largest) * 1.02)
    }
}

/// Aufsummierter Gewinn über die Verkaufstage, wie „Kumulierter Gewinn“ in der Webapp.
struct CumulativeChart: View {
    let days: [SalesStats.CumulativeDay]

    private struct Point: Identifiable {
        let day: SalesStats.CumulativeDay
        let date: Date
        var id: String { day.day }
    }

    var body: some View {
        let points = days.compactMap { day in DateCoding.date(from: day.day).map { Point(day: day, date: $0) } }
        let spansYears = Set(days.map { $0.day.prefix(4) }).count > 1
        Chart {
            RuleMark(y: .value("Null", 0))
                .foregroundStyle(Color.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(points) { point in
                LineMark(x: .value("Tag", point.date, unit: .day), y: .value("Kumuliert", point.day.total))
                    .foregroundStyle(Color.good)
                    .accessibilityLabel(DateCoding.displayText(point.day.day) ?? point.day.day)
                    .accessibilityValue("Kumuliert \(point.day.total.eur), dieser Tag \(point.day.profit.eurSigned) (\(salesText(point.day.count)))")
                if points.count == 1 {
                    PointMark(x: .value("Tag", point.date, unit: .day), y: .value("Kumuliert", point.day.total))
                        .foregroundStyle(Color.good)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: spansYears
                               ? .dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits)
                               : .dateTime.day(.twoDigits).month(.twoDigits))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(amount.eurRounded) }
                }
            }
        }
        .frame(height: 200)
        .environment(\.locale, Locale(identifier: "de_DE"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Liniendiagramm kumulierter Gewinn")
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let last = days.last else { return "" }
        let peak = days.map(\.total).max() ?? 0
        return "\(days.count) \(days.count == 1 ? "Verkaufstag" : "Verkaufstage"), zuletzt am "
            + "\(DateCoding.displayText(last.day) ?? last.day): \(last.total.eur). Höchststand \(peak.eur)"
    }
}

/// Ein Punkt je Verkauf: Einkaufspreis gegen Verkaufspreis. Gewinn als grüner Kreis, Verlust als rotes Dreieck,
/// damit das Vorzeichen nicht nur an der Farbe hängt.
struct PurchaseSaleChart: View {
    let sales: [SalesStats.Sale]

    var body: some View {
        let top = SalesChartScale.top(sales)
        let losses = sales.filter { $0.profit < 0 }.count
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach([0, top], id: \.self) { value in
                    LineMark(x: .value("Einkauf", value), y: .value("Verkauf", value), series: .value("Reihe", "Verkauf = Einkauf"))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
                ForEach(sales) { sale in
                    PointMark(x: .value("Einkauf", sale.purchasePrice), y: .value("Verkauf", sale.soldPrice))
                        .symbol(sale.profit < 0 ? BasicChartSymbolShape.triangle : .circle)
                        .symbolSize(sale.profit < 0 ? 70 : 55)
                        .foregroundStyle(sale.profit < 0 ? Color.bad : Color.good)
                        .accessibilityLabel(sale.title)
                        .accessibilityValue("Einkauf \(sale.purchasePrice.eur), Verkauf \(sale.soldPrice.eur), Gewinn \(sale.profit.eurSigned)")
                }
            }
            .chartXScale(domain: 0...top)
            .chartYScale(domain: 0...top)
            .chartXAxisLabel("Einkaufspreis", alignment: .center)
            .chartYAxisLabel("Verkaufspreis")
            .chartXAxis { amountAxis }
            .chartYAxis { amountAxis }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityLabel("Streudiagramm Einkaufspreis gegen Verkaufspreis")
            .accessibilityValue("\(salesText(sales.count)), \(sales.count - losses) mit Gewinn, \(losses) mit Verlust")

            HStack(spacing: 14) {
                legend(Image(systemName: "circle.fill"), "Gewinn", .good)
                if losses > 0 {
                    legend(Image(systemName: "triangle.fill"), "Verlust", .bad)
                }
                legend(Image(systemName: "line.diagonal"), "Verkauf = Einkauf", .secondary)
            }
            .font(.caption)
            .accessibilityHidden(true)
        }
    }

    private var amountAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 5)) { value in
            AxisGridLine()
            AxisValueLabel {
                if let amount = value.as(Double.self) { Text(amount.eurRounded) }
            }
        }
    }

    private func legend(_ symbol: Image, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            symbol.font(.system(size: 9)).foregroundStyle(color)
            Text(text).foregroundStyle(.secondary)
        }
    }
}
