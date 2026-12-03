import Foundation

/// Wo die Artikel liegen: auf dem eigenen Server oder nur auf diesem Gerät.
/// Der `ItemStore` kennt nur diese Schnittstelle. Die Methoden bekommen das Modell (oder seinen Schlüssel) statt nur
/// der UUID, damit die Server-Variante die `serverID` daraus lesen kann.
protocol ItemRepository: Sendable {
    func loadItems() async throws -> [Item]
    /// Legt einen Artikel mit der in der App vergebenen UUID an. Gibt es die UUID schon (ein früherer Versuch kam an,
    /// nur die Antwort nicht), bekommt dieser Artikel den aktuellen Stand.
    func createItem(id: UUID, _ input: ItemInput) async throws -> ItemKey
    func updateItem(_ item: Item, _ input: ItemInput) async throws
    func deleteItem(_ item: Item) async throws

    /// Hängt fertig aufbereitete JPEG-Fotos hinten an. Antwort in derselben Reihenfolge wie `jpegs`.
    func addImages(to item: ItemKey, jpegs: [Data]) async throws -> [ItemImage]
    /// Ein schon gelöschtes Foto gilt als erledigt.
    func deleteImage(_ image: ItemImage) async throws
    /// Speichert die Reihenfolge; das erste Foto ist das Titelbild.
    func reorderImages(of item: ItemKey, _ order: [ItemImage]) async throws
    func imageURL(_ image: ItemImage) -> URL?

    /// Einstellungen fürs Dashboard. Mit Server dieselben wie in der Webapp.
    func loadSettings() async throws -> DashboardSettings
    /// Speichert und gibt den gespeicherten Stand zurück. Geprüft wird vorher (`DashboardSettings.validated`).
    func saveSettings(_ settings: DashboardSettings) async throws -> DashboardSettings
}

/// Was die Speicher-Varianten brauchen, um einen Artikel wiederzufinden: die UUID und (auf dem Server) seine Nummer.
/// Nach dem Anlegen gibt es noch kein vollständiges `Item`, aber schon den Schlüssel für die Fotos.
struct ItemKey: Hashable, Sendable {
    let id: UUID
    var serverID: Int?
}

extension Item {
    var key: ItemKey { ItemKey(id: id, serverID: serverID) }
}

/// Artikel auf dem Reseller-Dashboard-Server, über die REST-API.
struct ServerRepository: ItemRepository {
    let client: APIClient

    func loadItems() async throws -> [Item] {
        try await client.fetchItems()
    }

    func createItem(id: UUID, _ input: ItemInput) async throws -> ItemKey {
        var input = input
        input.uuid = id
        do {
            let created = try await client.createItem(input)
            return ItemKey(id: id, serverID: created.id)
        } catch APIError.conflict(let existingID, _) {
            // Die UUID gibt es schon: Ein früherer Versuch kam an, nur die Antwort nicht (z. B. Zeitüberschreitung).
            // Dann ist es derselbe Artikel, und er bekommt den aktuellen Stand.
            input.uuid = nil
            try await client.updateItem(id: existingID, input)
            return ItemKey(id: id, serverID: existingID)
        }
    }

    func updateItem(_ item: Item, _ input: ItemInput) async throws {
        try await client.updateItem(id: try serverID(of: item.key), input)
    }

    func deleteItem(_ item: Item) async throws {
        try await client.deleteItem(id: try serverID(of: item.key))
    }

    func addImages(to item: ItemKey, jpegs: [Data]) async throws -> [ItemImage] {
        guard !jpegs.isEmpty else { return [] }
        return try await client.uploadImages(itemID: try serverID(of: item), jpegs: jpegs)
    }

    func deleteImage(_ image: ItemImage) async throws {
        guard let id = image.serverID else {
            throw APIError.network("Dieses Foto ist nicht auf dem Server gespeichert.")
        }
        do {
            try await client.deleteImage(id: id)
        } catch APIError.notFound {
            // Schon weg, z. B. weil beim letzten Versuch nur die Antwort verloren ging.
        }
    }

    func reorderImages(of item: ItemKey, _ order: [ItemImage]) async throws {
        try await client.setImageOrder(itemID: try serverID(of: item), imageIDs: order.compactMap(\.serverID))
    }

    func imageURL(_ image: ItemImage) -> URL? {
        client.absoluteURL(image.url)
    }

    func loadSettings() async throws -> DashboardSettings {
        do {
            return try await client.fetchSettings()
        } catch APIError.notFound {
            // Sehr alter Server ohne Einstellungen: Standardwerte, das Dashboard funktioniert trotzdem.
            return DashboardSettings()
        }
    }

    func saveSettings(_ settings: DashboardSettings) async throws -> DashboardSettings {
        try await client.saveSettings(settings)
    }

    private func serverID(of item: ItemKey) throws -> Int {
        guard let id = item.serverID else {
            throw APIError.network("Dieser Artikel ist nicht auf dem Server gespeichert.")
        }
        return id
    }
}
