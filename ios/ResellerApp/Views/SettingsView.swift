import SwiftUI

struct SettingsView: View {
    @Environment(ItemStore.self) private var store
    @AppStorage(StorageMode.key) private var storageMode: StorageMode = .local
    @AppStorage(StorageMode.serverURLKey) private var serverURL = ""
    /// Auswahl im Formular. „Mein Server“ wird erst nach einem erfolgreichen Verbindungstest zum aktiven Modus.
    @State private var choice: StorageMode = StorageMode.resolve()
    @State private var state: TestState = .idle

    private enum TestState {
        case idle, running, ok(Int), failed(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Speicherort", selection: $choice) {
                        ForEach(StorageMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Speicherort")
                } footer: {
                    Text("Bis zur Umzugs-Funktion sind die Daten auf dem Gerät und auf dem Server getrennt.")
                }

                if choice == .server {
                    Section {
                        TextField("http://192.168.1.20:3000", text: $serverURL)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Verbindung testen") { Task { await test() } }
                            .disabled(serverURL.trimmingCharacters(in: .whitespaces).isEmpty)
                        result
                    } header: {
                        Text("Server")
                    } footer: {
                        if storageMode == .server {
                            Text("Adresse deines Reseller-Dashboard-Servers. Unterwegs zuerst das VPN verbinden.")
                        } else {
                            Text("Noch aktiv: \(StorageMode.local.label). Umgeschaltet wird nach einem erfolgreichen Verbindungstest.")
                        }
                    }
                }

                DashboardSettingsSection()

                Section("Info") {
                    LabeledContent("Version", value: versionText)
                }
            }
            .navigationTitle("Einstellungen")
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: choice) { _, newChoice in
                state = .idle
                // Zurück aufs Gerät geht sofort, auf den Server erst nach dem Test.
                if newChoice == .local { storageMode = .local }
            }
            .onChange(of: storageMode) { _, mode in
                choice = mode
            }
        }
    }

    @ViewBuilder private var result: some View {
        switch state {
        case .idle:
            EmptyView()
        case .running:
            ProgressView()
        case .ok(let count):
            Label("Verbunden – \(count) Artikel gefunden", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.good)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(Color.bad)
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private func test() async {
        guard let url = APIClient.normalize(serverURL) else {
            state = .failed("Die Adresse ist ungültig. Beispiel: http://192.168.1.20:3000")
            return
        }
        state = .running
        do {
            let items = try await APIClient(baseURL: url).fetchItems()
            state = .ok(items.count)
            storageMode = .server
            store.configure(mode: .server, serverURL: serverURL)
            await store.load()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
