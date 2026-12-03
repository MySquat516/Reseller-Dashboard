import Foundation

/// Wo die Artikel liegen: auf dem eigenen Server oder (später) nur auf diesem Gerät.
/// Der `ItemStore` kennt nur diese Schnittstelle. Die Methoden bekommen das ganze Modell statt nur der ID,
/// damit die Server-Variante die `serverID` daraus lesen kann.
protocol ItemRepository: Sendable {
    func loadItems() async throws -> [Item]
    /// Legt einen Artikel mit der in der App vergebenen UUID an.
    func createItem(id: UUID, _ input: ItemInput) async throws
    func updateItem(_ item: Item, _ input: ItemInput) async throws
    func deleteItem(_ item: Item) async throws
    func imageURL(_ image: ItemImage) -> URL?
}

/// Artikel auf dem Reseller-Dashboard-Server, über die REST-API.
struct ServerRepository: ItemRepository {
    let client: APIClient

    func loadItems() async throws -> [Item] {
        try await client.fetchItems()
    }

    func createItem(id: UUID, _ input: ItemInput) async throws {
        var input = input
        input.uuid = id
        do {
            _ = try await client.createItem(input)
        } catch APIError.conflict(let existingID, _) {
            // Die UUID gibt es schon: Ein früherer Versuch kam an, nur die Antwort nicht (z. B. Zeitüberschreitung).
            // Dann ist es derselbe Artikel, und er bekommt den aktuellen Stand.
            input.uuid = nil
            try await client.updateItem(id: existingID, input)
        }
    }

    func updateItem(_ item: Item, _ input: ItemInput) async throws {
        try await client.updateItem(id: try serverID(of: item), input)
    }

    func deleteItem(_ item: Item) async throws {
        try await client.deleteItem(id: try serverID(of: item))
    }

    func imageURL(_ image: ItemImage) -> URL? {
        client.absoluteURL(image.url)
    }

    private func serverID(of item: Item) throws -> Int {
        guard let id = item.serverID else {
            throw APIError.network("Dieser Artikel ist nicht auf dem Server gespeichert.")
        }
        return id
    }
}
