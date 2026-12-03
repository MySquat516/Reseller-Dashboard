import SwiftUI

@main
struct ResellerAppMain: App {
    @State private var store = ItemStore()
    @AppStorage(StorageMode.key) private var storageMode: StorageMode = .local
    @AppStorage(StorageMode.serverURLKey) private var serverURL = ""

    init() {
        // Beim ersten Start nach dem Update den Modus festlegen (Bestandsnutzer mit Serveradresse bleiben beim Server).
        StorageMode.resolve()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .onChange(of: storageMode, initial: true) { _, mode in
                    store.configure(mode: mode, serverURL: serverURL)
                }
                .onChange(of: serverURL) { _, address in
                    store.configure(mode: storageMode, serverURL: address)
                }
        }
    }
}
