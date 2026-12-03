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
        let key = try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
        XCTAssertEqual(key, ItemKey(id: uuid, serverID: 1), "Schlüssel für die Fotos danach")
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
        let key = try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
        XCTAssertEqual(calls, ["POST /api/items", "PUT /api/items/17"])
        XCTAssertEqual(key, ItemKey(id: uuid, serverID: 17))
        XCTAssertEqual(putBody?["title"] as? String, "A")
        XCTAssertNil(putBody?["uuid"], "beim Ändern wird keine UUID gesendet")
    }

    func testCreateOtherErrorsArePassedOn() async {
        StubURLProtocol.handler = { _ in (400, Data(#"{"error":"Titel fehlt"}"#.utf8)) }
        do {
            _ = try await makeRepository().createItem(id: uuid, APIClientTests.sampleInput())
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

    func testUploadSendsJPEGsAsMultipartField() async throws {
        StubURLProtocol.handler = { _ in
            (201, Data(#"{"uploaded":2,"ids":[8,9],"images":[{"id":8,"uuid":"11111111-1111-4111-8111-111111111111","url":"/uploads/x.jpg"},{"id":9,"uuid":"22222222-2222-4222-8222-222222222222","url":"/uploads/y.jpg"}]}"#.utf8))
        }
        let images = try await makeRepository().addImages(
            to: ItemKey(id: uuid, serverID: 5), jpegs: [Data("JPEG-EINS".utf8), Data("JPEG-ZWEI".utf8)]
        )
        XCTAssertEqual(images.map(\.serverID), [8, 9])
        XCTAssertEqual(images.map(\.url), ["/uploads/x.jpg", "/uploads/y.jpg"])
        XCTAssertEqual(images[0].id, UUID(uuidString: "11111111-1111-4111-8111-111111111111"))

        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/items/5/images")
        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="), contentType)
        let body = String(decoding: try XCTUnwrap(StubURLProtocol.lastBody), as: UTF8.self)
        XCTAssertEqual(body.components(separatedBy: #"name="images""#).count - 1, 2, "zwei Dateien im Feld images")
        XCTAssertEqual(body.components(separatedBy: "Content-Type: image/jpeg").count - 1, 2)
        XCTAssertTrue(body.contains("JPEG-EINS") && body.contains("JPEG-ZWEI"))
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        XCTAssertTrue(body.hasSuffix("--\(boundary)--\r\n"))
    }

    func testUploadWithFewerImagesInAnswerFails() async {
        StubURLProtocol.handler = { _ in (201, Data(#"{"uploaded":0,"ids":[],"images":[]}"#.utf8)) }
        do {
            _ = try await makeRepository().addImages(to: ItemKey(id: uuid, serverID: 5), jpegs: [Data("A".utf8)])
            XCTFail("Fehler erwartet")
        } catch {}
    }

    func testDeleteImageUsesServerIDAndAcceptsAlreadyDeleted() async throws {
        StubURLProtocol.handler = { _ in (404, Data(#"{"error":"Nicht gefunden"}"#.utf8)) }
        try await makeRepository().deleteImage(ItemImage(id: uuid, serverID: 12, url: "/uploads/a.jpg"))
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/images/12")
    }

    func testDeleteImageOtherErrorsArePassedOn() async {
        StubURLProtocol.handler = { _ in (500, Data(#"{"error":"Kaputt"}"#.utf8)) }
        do {
            try await makeRepository().deleteImage(ItemImage(id: uuid, serverID: 12, url: "/uploads/a.jpg"))
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Der Server meldet: Kaputt")
        }
    }

    func testReorderSendsServerIDsInOrder() async throws {
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let order = [ItemImage(id: UUID(), serverID: 9, url: "b"), ItemImage(id: UUID(), serverID: 8, url: "a")]
        try await makeRepository().reorderImages(of: ItemKey(id: uuid, serverID: 5), order)
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "PUT")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/items/5/images/order")
        XCTAssertEqual(try lastJSON()["ids"] as? [Int], [9, 8])
    }

    func testPhotosOfItemWithoutServerIDAreNotSent() async {
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let key = ItemKey(id: uuid)
        do {
            _ = try await makeRepository().addImages(to: key, jpegs: [Data("A".utf8)])
            XCTFail("Fehler erwartet")
        } catch {}
        do {
            try await makeRepository().reorderImages(of: key, [])
            XCTFail("Fehler erwartet")
        } catch {}
        XCTAssertNil(StubURLProtocol.lastRequest, "keine Anfrage an den Server")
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

    /// Upload bricht ab: Der Artikel steht trotzdem in der Liste, die Meldung sagt, dass nur Fotos fehlen.
    /// Der erneute Versuch legt nichts doppelt an und lädt nur die fehlenden Fotos hoch.
    @MainActor
    func testStorePhotoFailureKeepsItemAndRetryUploadsOnlyTheRest() async throws {
        let repository = FakeRepository()
        repository.failUploadOnBatch = 2
        let store = ItemStore(repository: repository)
        let newID = UUID()
        let photos = PhotoEditor()
        photos.add((1...7).map { _ in PhotoEditor.NewPhoto(jpeg: Data([1]), preview: nil) })

        do {
            try await store.save(nil, newID: newID, input: APIClientTests.sampleInput(), photos: photos)
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertTrue(error is PhotosNotSavedError)
            XCTAssertTrue(error.localizedDescription.hasPrefix("Der Artikel ist gespeichert"), error.localizedDescription)
        }
        XCTAssertEqual(store.items.map(\.id), [newID], "Artikel steht in der Liste")
        XCTAssertEqual(repository.imageCount(of: newID), 5)

        try await store.save(nil, newID: newID, input: APIClientTests.sampleInput(), photos: photos)
        XCTAssertEqual(repository.created, [newID, newID], "gleiche UUID, also derselbe Artikel")
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(repository.uploadBatches, [5, 2], "zweiter Versuch nur die fehlenden 2")
        XCTAssertEqual(repository.imageCount(of: newID), 7)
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
    /// Protokoll der Foto-Aufrufe, z. B. "löschen a.jpg", "hochladen 5", "ordnen x,y".
    var photoCalls: [String] = []
    var uploadBatches: [Int] = []
    /// Lässt den n-ten Upload (ab 1) einmal fehlschlagen.
    var failUploadOnBatch: Int?
    private var uploadsSeen = 0

    func loadItems() async throws -> [Item] {
        if let loadError { throw loadError }
        return items
    }

    func createItem(id: UUID, _ input: ItemInput) async throws -> ItemKey {
        created.append(id)
        // Wie die echten Varianten: dieselbe UUID ist derselbe Artikel.
        if !items.contains(where: { $0.id == id }) {
            items.append(Item(id: id, title: input.title, status: input.status, images: []))
        }
        return ItemKey(id: id)
    }

    func addImages(to item: ItemKey, jpegs: [Data]) async throws -> [ItemImage] {
        uploadsSeen += 1
        if uploadsSeen == failUploadOnBatch { throw APIError.network("Zeitüberschreitung.") }
        uploadBatches.append(jpegs.count)
        photoCalls.append("hochladen \(jpegs.count)")
        let images = jpegs.map { _ in ItemImage(id: UUID(), url: "\(UUID().uuidString).jpg") }
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].images.append(contentsOf: images)
        }
        return images
    }

    func deleteImage(_ image: ItemImage) async throws {
        photoCalls.append("löschen \(image.url)")
        for index in items.indices { items[index].images.removeAll { $0.id == image.id } }
    }

    func reorderImages(of item: ItemKey, _ order: [ItemImage]) async throws {
        photoCalls.append("ordnen " + order.map(\.url).joined(separator: ","))
    }

    var storedSettings = DashboardSettings()
    var settingsError: Error?
    var savedSettings: [DashboardSettings] = []

    func loadSettings() async throws -> DashboardSettings {
        if let settingsError { throw settingsError }
        return storedSettings
    }

    func saveSettings(_ settings: DashboardSettings) async throws -> DashboardSettings {
        savedSettings.append(settings)
        storedSettings = settings
        return settings
    }

    func imageCount(of id: UUID) -> Int {
        items.first { $0.id == id }?.images.count ?? 0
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
