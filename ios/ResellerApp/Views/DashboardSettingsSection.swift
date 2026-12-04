import SwiftUI

/// Abschnitt „Dashboard“ in den Einstellungen: Standard-Zeitraum, Ladenhüter-Grenze, Monatsziel.
/// Gespeichert wird wie in der Webapp, sobald ein Feld verlassen wird; der Zeitraum sofort.
struct DashboardSettingsSection: View {
    @Environment(ItemStore.self) private var store

    @State private var deadDaysText = ""
    @State private var goalText = ""
    @State private var message: String?
    @State private var isSaving = false
    @FocusState private var focus: Field?

    private enum Field {
        case deadDays, goal
    }

    var body: some View {
        Section {
            Picker("Standard-Zeitraum", selection: periodBinding) {
                ForEach(StatsPeriod.allCases) { Text($0.label).tag($0) }
            }

            LabeledContent("Ladenhüter ab") {
                HStack(spacing: 4) {
                    TextField("60", text: $deadDaysText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: .deadDays)
                    Text("Tagen").foregroundStyle(.secondary)
                }
                .frame(maxWidth: 140)
            }

            LabeledContent("Monatsziel (Gewinn)") {
                HStack(spacing: 4) {
                    TextField("aus", text: $goalText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: .goal)
                    Text("€").foregroundStyle(.secondary)
                }
                .frame(maxWidth: 140)
            }

            if let message {
                Label(message, systemImage: "xmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.bad)
            }
        } header: {
            Text("Dashboard")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ladenhüter: unverkaufte Artikel, die so lange liegen (reservierte nicht). Monatsziel leer lassen = aus.")
                Text(store.mode == .server
                     ? "Gilt auch für die Webapp auf deinem Server."
                     : "Gespeichert auf diesem Gerät.")
                if let notice = store.settingsNotice {
                    Text(notice).foregroundStyle(Color.warn)
                }
            }
        }
        .disabled(isSaving || store.repository == nil)
        .onAppear(perform: syncTexts)
        .onChange(of: store.settings) { _, _ in
            if focus == nil { syncTexts() }
        }
        .onChange(of: focus) { old, _ in
            if old != nil { Task { await saveTexts() } }
        }
        .onDisappear {
            Task { await saveTexts() }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focus != nil {
                    Spacer()
                    Button("Fertig") { focus = nil }
                }
            }
        }
    }

    private var periodBinding: Binding<StatsPeriod> {
        Binding(
            get: { store.settings.defaultPeriod },
            set: { period in
                var new = store.settings
                new.defaultPeriod = period
                Task { await save(new) }
            }
        )
    }

    private func syncTexts() {
        deadDaysText = String(store.settings.deadDays)
        goalText = NumberParsing.text(store.settings.monthlyGoal)
    }

    /// Übernimmt die beiden Textfelder, wenn sie sich geändert haben.
    private func saveTexts() async {
        var new = store.settings
        let days = deadDaysText.trimmingCharacters(in: .whitespaces)
        guard let deadDays = Int(days) else {
            message = DashboardSettings.ValidationError.deadDays.localizedDescription
            syncTexts()
            return
        }
        new.deadDays = deadDays
        let goal = goalText.trimmingCharacters(in: .whitespaces)
        if goal.isEmpty {
            new.monthlyGoal = nil
        } else if let value = NumberParsing.parse(goal) {
            new.monthlyGoal = value
        } else {
            message = DashboardSettings.ValidationError.goal.localizedDescription
            syncTexts()
            return
        }
        guard new != store.settings else { return }
        await save(new)
    }

    private func save(_ new: DashboardSettings) async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await store.saveSettings(new)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        // Gespeicherter Stand (z. B. auf Cent gerundet) oder bei einem Fehler der alte Wert.
        syncTexts()
    }
}
