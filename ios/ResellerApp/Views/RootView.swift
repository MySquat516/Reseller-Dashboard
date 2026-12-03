import SwiftUI

struct RootView: View {
    @Environment(ItemStore.self) private var store
    private enum Tab: Hashable {
        case items, dashboard, settings
    }

    /// Die Einstellungen öffnen sich nur, wenn die App auf den Server zeigt, aber keine Adresse hat.
    /// Im lokalen Modus startet sie in der Artikelliste.
    @State private var tab: Tab = StorageMode.needsSetup() ? .settings : .items

    var body: some View {
        TabView(selection: $tab) {
            ItemsView()
                .tabItem { Label("Artikel", systemImage: "shippingbox") }
                .tag(Tab.items)

            NavigationStack {
                ContentUnavailableView(
                    "Dashboard folgt",
                    systemImage: "chart.bar",
                    description: Text("Kommt in der nächsten Phase.")
                )
                .navigationTitle("Dashboard")
            }
            .tabItem { Label("Dashboard", systemImage: "chart.bar") }
            .tag(Tab.dashboard)

            SettingsView()
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        // Einstellungen fürs Dashboard: beim Start und nach jedem Wechsel von Speicherort oder Serveradresse.
        .task(id: store.configurationID) {
            await store.loadSettings()
        }
    }
}
