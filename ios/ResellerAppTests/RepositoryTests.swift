import XCTest
@testable import ResellerApp

/// `ServerRepository` gegen den nachgebauten Server (`StubURLProtocol`) und `ItemStore` mit einer Test-Variante.
final class RepositoryTests: XCTestCase {
    private let uuid = UUID(uuidString: "0F8FAD5B-D9CB-469F-A165-70867728950E")!

    private func makeRepository() -> ServerRepository {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let client = APIClient(baseURL: URL(string: "http://server:3000")!, session: URLSession(configuration: config))
        return ServerRepository(client: client)
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        StubURLProtocol.lastRequest = nil
        StubURLProtocol.lastBody = nil
    }

    private func lastJSON() throws -> [String: Any] {
        let body = try XCTUnwrap(StubURLProtocol.lastBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    // MARK: ServerRepository

    func testCreateSendsUUIDFromApp() async throws {
        StubURLProtocol.handler = { _ in (201, Data(#"{"id":1,"uuid":"0f8fad5b-d9cb-469f-a165-70867728950e"}"#.utf8)) }
        try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/items")
        XCTAssertEqual(try lastJSON()["uuid"] as? String, "0f8fad5b-d9cb-469f-a165-70867728950e")
    }

    /// Ein früherer Versuch kam an, nur die Antwort nicht: Der Server meldet 409, die App ändert den vorhandenen Artikel.
    func testCreateWithTakenUUIDUpdatesExistingItem() async throws {
        var calls: [String] = []
        var putBody: [String: Any]?
        StubURLProtocol.handler = { request in
            calls.append("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            if request.httpMethod == "POST" {
                return (409, Data(#"{"error":"Einen Artikel mit dieser UUID gibt es schon","id":17}"#.utf8))
            }
            putBody = StubURLProtocol.lastBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return (200, Data(#"{"ok":true}"#.utf8))
        }
        try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
        XCTAssertEqual(calls, ["POST /api/items", "PUT /api/items/17"])
        XCTAssertEqual(putBody?["title"] as? String, "A")
        XCTAssertNil(putBody?["uuid"], "beim Ändern wird keine UUID gesendet")
    }

    func testCreateOtherErrorsArePassedOn() async {
        StubURLProtocol.handler = { _ in (400, Data(#"{"error":"Titel fehlt"}"#.utf8)) }
        do {
            try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Der Server meldet: Titel fehlt")
        }
    }

    func testUpdateAndDeleteUseServerID() async throws {
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let item = Item(id: uuid, serverID: 5, title: "A", status: .online, images: [])
        let repository = makeRepository()

        try await repository.updateItem(item, APIClientTests.sampleInput())
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "PUT")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/items/5")
        XCTAssertNil(try lastJSON()["uuid"])

        try await repository.deleteItem(item)
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/items/5")
    }

    func testItemWithoutServerIDIsNotSent() async {
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let item = Item(id: uuid, title: "Nur lokal", status: .lager, images: [])
        do {
            try await makeRepository().deleteItem(item)
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertNil(StubURLProtocol.lastRequest, "keine Anfrage an den Server")
        }
    }

    func testImageURL() {
        let image = ItemImage(id: uuid, serverID: 3, url: "/uploads/a.jpg")
        XCTAssertEqual(makeRepository().imageURL(image)?.absoluteString, "http://server:3000/uploads/a.jpg")
    }

    // MARK: ItemStore

    @MainActor
    func testStoreCreatesWithFormUUIDThenUpdatesAndDeletes() async throws {
        let repository = FakeRepository()
        let store = ItemStore(repository: repository)
        let newID = UUID()

        try await store.save(nil, newID: newID, input: APIClientTests.sampleInput())
        XCTAssertEqual(repository.created, [newID])
        XCTAssertEqual(store.items.map(\.id), [newID], "nach dem Speichern neu geladen")

        try await store.save(store.items[0], newID: UUID(), input: APIClientTests.sampleInput())
        XCTAssertEqual(repository.updated, [newID])
        XCTAssertEqual(repository.created, [newID], "Ändern legt nichts an")

        try await store.delete(store.items[0])
        XCTAssertEqual(repository.deleted, [newID])
        XCTAssertTrue(store.items.isEmpty)
    }

    @MainActor
    func testStoreShowsLoadError() async {
        let repository = FakeRepository()
        repository.loadError = APIError.serverTooOld
        let store = ItemStore(repository: repository)
        await store.load()
        XCTAssertEqual(store.errorMessage, "Der Server ist zu alt. Bitte aktualisieren.")
    }
}

/// Speicher-Variante im Arbeitsspeicher, die mitschreibt, was aufgerufen wurde.
final class FakeRepository: ItemRepository, @unchecked Sendable {
    var items: [Item] = []
    var created: [UUID] = []
    var updated: [UUID] = []
    var deleted: [UUID] = []
    var loadError: Error?

    func loadItems() async throws -> [Item] {
        if let loadError { throw loadError }
        return items
    }

    func createItem(id: UUID, _ input: ItemInput) async throws {
        created.append(id)
        items.append(Item(id: id, title: input.title, status: input.status, images: []))
    }

    func updateItem(_ item: Item, _ input: ItemInput) async throws {
        updated.append(item.id)
    }

    func deleteItem(_ item: Item) async throws {
        deleted.append(item.id)
        items.removeAll { $0.id == item.id }
    }

    func imageURL(_ image: ItemImage) -> URL? { nil }
}
