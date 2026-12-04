import Foundation
import Observation

/// Hält die Artikel im Speicher und spricht mit genau einer Speicher-Variante (`ItemRepository`), je nach Modus.
@MainActor
@Observable
final class ItemStore {
    private(set) var items: [Item] = []
    private(set) var isLoading = false
    var errorMessage: String?
    /// Ändert sich, wenn Modus oder Serveradresse wechseln (Auslöser zum Neuladen).
    private(set) var configurationID = 0
    /// Einstellungen fürs Dashboard (mit Server dieselben wie in der Webapp).
    private(set) var settings = DashboardSettings()
    /// Hinweis, wenn die Einstellungen nicht geladen werden konnten; dann gelten die Standardwerte.
    private(set) var settingsNotice: String?
    /// Zeitraum, den Dashboard und Verkäufe gemeinsam zeigen; `nil` = Standard aus den Einstellungen.
    /// Gilt wie in der Webapp nur bis zum nächsten Start oder Wechsel des Speicherorts.
    var periodChoice: StatsPeriod?
    var activePeriod: StatsPeriod { periodChoice ?? settings.defaultPeriod }
    /// Ladenhüter-Grenze im Dashboard, gilt genauso lange; `nil` = Einstellung.
    var deadDaysChoice: Int?
    var activeDeadDays: Int { deadDaysChoice ?? settings.deadDays }

    private(set) var mode: StorageMode?
    private(set) var repository: (any ItemRepository)?
    private var serverURL: URL?
    /// Die lokale Datenbank wird nur einmal geöffnet und beim Hin- und Herschalten weiterverwendet.
    private var localRepository: LocalRepository?
    /// Meldung, wenn die lokale Datenbank nicht geöffnet werden konnte (die Datei bleibt dann unangetastet).
    private var setupError: String?
    private let openLocal: () throws -> LocalRepository

    nonisolated init(openLocal: @escaping () throws -> LocalRepository = LocalRepository.openDefault) {
        self.openLocal = openLocal
    }

    /// Für Tests: Store mit fester Speicher-Variante.
    init(repository: any ItemRepository) {
        self.openLocal = LocalRepository.openDefault
        self.repository = repository
    }

    func configure(mode: StorageMode, serverURL raw: String) {
        let url = mode == .server ? APIClient.normalize(raw) : nil
        guard mode != self.mode || url?.absoluteString != serverURL?.absoluteString else { return }
        self.mode = mode
        serverURL = url
        setupError = nil
        switch mode {
        case .server:
            repository = url.map { ServerRepository(client: APIClient(baseURL: $0)) }
        case .local:
            do {
                if localRepository == nil { localRepository = try openLocal() }
                repository = localRepository
            } catch {
                repository = nil
                setupError = "Die Daten auf diesem Gerät konnten nicht geöffnet werden: \(error.localizedDescription)"
            }
        }
        items = []
        errorMessage = nil
        settings = DashboardSettings()
        settingsNotice = nil
        periodChoice = nil
        deadDaysChoice = nil
        configurationID += 1
    }

    func load() async {
        guard let repository else {
            items = []
            errorMessage = setupError ?? "Noch keine Serveradresse eingestellt (Tab „Einstellungen“)."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await repository.loadItems()
            errorMessage = nil
        } catch APIError.cancelled {
            // Abgebrochen (z. B. beim Wegwischen von „Ziehen zum Aktualisieren“): kein Fehler.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Ändert `item` oder legt, wenn `item` fehlt, einen neuen Artikel mit der UUID `newID` an, und speichert danach
    /// die Änderungen an den Fotos. Das Formular vergibt `newID` einmal und nutzt sie auch bei einem erneuten Versuch;
    /// dann wird nur noch erledigt, was beim letzten Mal gefehlt hat.
    func save(_ item: Item?, newID: UUID, input: ItemInput, photos: PhotoEditor? = nil) async throws {
        let repository = try requireRepository()
        let key: ItemKey
        if let item {
            try await repository.updateItem(item, input)
            key = item.key
        } else {
            key = try await repository.createItem(id: newID, input)
        }
        if let photos {
            do {
                try await photos.save(to: key, using: repository)
            } catch APIError.cancelled {
                await load()
                throw APIError.cancelled
            } catch {
                // Der Artikel selbst ist gespeichert und soll in der Liste stehen.
                await load()
                throw PhotosNotSavedError(reason: error.localizedDescription)
            }
        }
        await load()
    }

    func delete(_ item: Item) async throws {
        let repository = try requireRepository()
        try await repository.deleteItem(item)
        items.removeAll { $0.id == item.id }
    }

    func loadSettings() async {
        guard let repository else { return }
        do {
            settings = try await repository.loadSettings()
            settingsNotice = nil
        } catch APIError.cancelled {
            // Abgebrochen, der bisherige Stand bleibt.
        } catch {
            settingsNotice = "Einstellungen nicht geladen, es gelten die Standardwerte. \(error.localizedDescription)"
        }
    }

    /// Prüft wie der Server und speichert. Bei einem Fehler bleibt der bisherige Stand.
    func saveSettings(_ new: DashboardSettings) async throws {
        let repository = try requireRepository()
        settings = try await repository.saveSettings(try new.validated())
        settingsNotice = nil
    }

    func imageURL(for image: ItemImage?) -> URL? {
        guard let image else { return nil }
        return repository?.imageURL(image)
    }

    private func requireRepository() throws -> any ItemRepository {
        guard let repository else {
            throw APIError.network(setupError ?? "Noch keine Serveradresse eingestellt.")
        }
        return repository
    }
}
