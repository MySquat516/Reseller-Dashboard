import SQLiteData
import XCTest
@testable import ResellerApp

/// `LocalRepository` mit einer Datenbank im Arbeitsspeicher.
final class LocalRepositoryTests: XCTestCase {
    private let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("uploads")

    /// Uhr, die in Tests vorgestellt werden kann.
    private final class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_780_000_000)   // 2026-05-28 20:26:40 UTC
    }

    private func makeRepository(clock: Clock = Clock()) throws -> LocalRepository {
        var repository = LocalRepository(database: try LocalDatabase.inMemory(), photosFolder: folder)
        repository.now = { clock.date }
        return repository
    }

    private func input(_ title: String = "Hoodie") -> ItemInput {
        ItemInput(title: title, description: "Grau", size: "M", category: "Pullover", brand: "Nike", condition: "Gut",
                  status: .zuVersenden, purchasePrice: 8.5, purchaseDate: "2026-09-01", listingPrice: 30,
                  listedDate: "2026-09-02", soldPrice: 25, soldDate: "2026-10-12", platform: "Vinted", buyer: "Anna",
                  paymentMethod: "PayPal", paymentStatus: "bezahlt", fees: 1.5, shippingCost: 4.19, carrier: "DHL",
                  trackingNumber: "00340", notes: "Notiz")
    }

    func testCreateAndLoadKeepsAllFields() async throws {
        let repository = try makeRepository()
        let id = UUID()
        _ = try await repository.createItem(id: id, input())
        let items = try await repository.loadItems()
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.id, id)
        XCTAssertNil(item.serverID)
        XCTAssertEqual(item.title, "Hoodie")
        XCTAssertEqual(item.description, "Grau")
        XCTAssertEqual(item.size, "M")
        XCTAssertEqual(item.category, "Pullover")
        XCTAssertEqual(item.brand, "Nike")
        XCTAssertEqual(item.condition, "Gut")
        XCTAssertEqual(item.status, .zuVersenden)
        XCTAssertEqual(item.purchasePrice, 8.5)
        XCTAssertEqual(item.purchaseDate, "2026-09-01")
        XCTAssertEqual(item.listingPrice, 30)
        XCTAssertEqual(item.listedDate, "2026-09-02")
        XCTAssertEqual(item.soldPrice, 25)
        XCTAssertEqual(item.soldDate, "2026-10-12")
        XCTAssertEqual(item.platform, "Vinted")
        XCTAssertEqual(item.buyer, "Anna")
        XCTAssertEqual(item.paymentMethod, "PayPal")
        XCTAssertEqual(item.paymentStatus, "bezahlt")
        XCTAssertEqual(item.fees, 1.5)
        XCTAssertEqual(item.shippingCost, 4.19)
        XCTAssertEqual(item.carrier, "DHL")
        XCTAssertEqual(item.trackingNumber, "00340")
        XCTAssertEqual(item.notes, "Notiz")
        XCTAssertEqual(item.createdAt, "2026-05-28 20:26:40", "Format wie datetime('now') auf dem Server, in UTC")
        XCTAssertEqual(item.profit, 25 - 8.5 - 1.5 - 4.19)
        XCTAssertTrue(item.images.isEmpty)
    }

    func testEmptyNumbersAndDatesStayEmpty() async throws {
        let repository = try makeRepository()
        var empty = input()
        empty.purchasePrice = nil
        empty.purchaseDate = nil
        empty.soldPrice = nil
        empty.fees = nil
        _ = try await repository.createItem(id: UUID(), empty)
        let item = try await repository.loadItems()[0]
        XCTAssertNil(item.purchasePrice)
        XCTAssertNil(item.purchaseDate)
        XCTAssertNil(item.soldPrice)
        XCTAssertNil(item.fees)
        XCTAssertNil(item.profit)
    }

    func testNewestFirstAlsoWithinTheSameSecond() async throws {
        let clock = Clock()
        let repository = try makeRepository(clock: clock)
        _ = try await repository.createItem(id: UUID(), input("Alt"))
        clock.date += 60
        _ = try await repository.createItem(id: UUID(), input("Neu"))
        _ = try await repository.createItem(id: UUID(), input("Neuer in derselben Sekunde"))
        let titles = try await repository.loadItems().map(\.title)
        XCTAssertEqual(titles, ["Neuer in derselben Sekunde", "Neu", "Alt"])
    }

    func testUpdateChangesFieldsAndUpdatedAtButNotCreatedAt() async throws {
        let clock = Clock()
        let repository = try makeRepository(clock: clock)
        let id = UUID()
        _ = try await repository.createItem(id: id, input())
        let before = try await repository.loadItems()[0]
        clock.date += 3600
        var changed = input("Hoodie grau")
        changed.status = .versendet
        changed.soldPrice = nil
        try await repository.updateItem(before, changed)

        let after = try await repository.loadItems()[0]
        XCTAssertEqual(after.id, id)
        XCTAssertEqual(after.title, "Hoodie grau")
        XCTAssertEqual(after.status, .versendet)
        XCTAssertNil(after.soldPrice, "geleertes Feld wird geleert")
        XCTAssertEqual(after.createdAt, before.createdAt)
        let updatedAt = try await repository.database.read { db in
            try ItemRecord.find(id).fetchOne(db)?.updatedAt
        }
        XCTAssertEqual(updatedAt, "2026-05-28 21:26:40")
    }

    func testUpdateOfMissingItemFails() async throws {
        let repository = try makeRepository()
        let ghost = Item(id: UUID(), title: "Weg", status: .lager, images: [])
        do {
            try await repository.updateItem(ghost, input())
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Der Artikel wurde auf diesem Gerät nicht gefunden.")
        }
    }

    /// Wie auf dem Server: Dieselbe UUID noch einmal (erneuter Versuch des Formulars) ändert den Artikel,
    /// statt einen zweiten anzulegen oder abzubrechen.
    func testCreatingTheSameUUIDAgainUpdatesTheItem() async throws {
        let clock = Clock()
        let repository = try makeRepository(clock: clock)
        let id = UUID()
        _ = try await repository.createItem(id: id, input("Erster"))
        clock.date += 3600
        let key = try await repository.createItem(id: id, input("Zweiter"))
        XCTAssertEqual(key, ItemKey(id: id))
        let items = try await repository.loadItems()
        XCTAssertEqual(items.map(\.title), ["Zweiter"])
        XCTAssertEqual(items[0].createdAt, "2026-05-28 20:26:40", "Anlegezeit bleibt")
    }

    func testDeleteRemovesItemAndItsImageRows() async throws {
        let repository = try makeRepository()
        let keep = UUID(), gone = UUID()
        _ = try await repository.createItem(id: keep, input("Bleibt"))
        _ = try await repository.createItem(id: gone, input("Weg"))
        try await repository.database.write { db in
            try ImageRecord.insert {
                ImageRecord(id: UUID(), itemID: gone, filename: "a.jpg", position: 1)
                ImageRecord(id: UUID(), itemID: gone, filename: "b.jpg", position: 2)
                ImageRecord(id: UUID(), itemID: keep, filename: "c.jpg", position: 1)
            }.execute(db)
        }
        let loaded = try await repository.loadItems()
        XCTAssertEqual(loaded.first { $0.id == gone }?.images.map(\.url), ["a.jpg", "b.jpg"], "Reihenfolge nach position")

        try await repository.deleteItem(try XCTUnwrap(loaded.first { $0.id == gone }))
        let remaining = try await repository.loadItems()
        XCTAssertEqual(remaining.map(\.title), ["Bleibt"])
        XCTAssertEqual(remaining[0].images.map(\.url), ["c.jpg"])
        let imageCount = try await repository.database.read { db in try ImageRecord.fetchCount(db) }
        XCTAssertEqual(imageCount, 1, "Bildzeilen des gelöschten Artikels sind weg")
    }

    func testUnknownStatusFallsBackToLager() async throws {
        let repository = try makeRepository()
        let id = UUID()
        _ = try await repository.createItem(id: id, input())
        try await repository.database.write { db in
            try db.execute(sql: "UPDATE items SET status = 'irgendwas-neues' WHERE id = ?", arguments: [id.uuidString.lowercased()])
        }
        let status = try await repository.loadItems()[0].status
        XCTAssertEqual(status, .lager)
    }

    func testUUIDsAreStoredLowercaseLikeOnTheServer() async throws {
        let repository = try makeRepository()
        let id = UUID(uuidString: "0F8FAD5B-D9CB-469F-A165-70867728950E")!
        _ = try await repository.createItem(id: id, input())
        let raw = try await repository.database.read { db in try String.fetchOne(db, sql: "SELECT id FROM items") }
        XCTAssertEqual(raw, "0f8fad5b-d9cb-469f-a165-70867728950e")
    }

    func testImageURLPointsIntoPhotosFolder() throws {
        let repository = try makeRepository()
        XCTAssertEqual(repository.imageURL(ItemImage(id: UUID(), url: "abc.jpg")), folder.appendingPathComponent("abc.jpg"))
        XCTAssertNil(repository.imageURL(ItemImage(id: UUID(), url: "../geheim.jpg")))
        XCTAssertNil(repository.imageURL(ItemImage(id: UUID(), url: "")))
    }

    func testMigrationIsRepeatable() throws {
        let database = try LocalDatabase.inMemory()
        XCTAssertNoThrow(try LocalDatabase.migrate(database), "zweites Migrieren ändert nichts")
    }
}

/// Modus-Wahl und Umschalten im `ItemStore`.
final class StorageModeTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "StorageModeTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testNewUsersStartLocal() {
        XCTAssertEqual(StorageMode.resolve(in: defaults), .local)
        XCTAssertEqual(defaults.string(forKey: StorageMode.key), "local", "wird beim ersten Start gespeichert")
        XCTAssertFalse(StorageMode.needsSetup(in: defaults))
    }

    func testExistingUsersWithServerAddressStayOnServer() {
        defaults.set("http://192.168.1.20:3000", forKey: StorageMode.serverURLKey)
        XCTAssertEqual(StorageMode.resolve(in: defaults), .server)
        XCTAssertEqual(defaults.string(forKey: StorageMode.key), "server")
    }

    func testBlankAddressCountsAsNone() {
        defaults.set("   ", forKey: StorageMode.serverURLKey)
        XCTAssertEqual(StorageMode.resolve(in: defaults), .local)
    }

    func testSavedModeWins() {
        defaults.set("local", forKey: StorageMode.key)
        defaults.set("http://192.168.1.20:3000", forKey: StorageMode.serverURLKey)
        XCTAssertEqual(StorageMode.resolve(in: defaults), .local)
    }

    func testSettingsOnlyWhenServerWithoutAddress() {
        defaults.set("server", forKey: StorageMode.key)
        XCTAssertTrue(StorageMode.needsSetup(in: defaults))
        defaults.set("http://nas:3000", forKey: StorageMode.serverURLKey)
        XCTAssertFalse(StorageMode.needsSetup(in: defaults))
    }

    @MainActor
    func testStoreSwitchesBetweenLocalAndServer() async throws {
        var opened = 0
        let store = ItemStore(openLocal: {
            opened += 1
            return LocalRepository(database: try LocalDatabase.inMemory(), photosFolder: URL(fileURLWithPath: NSTemporaryDirectory()))
        })

        store.configure(mode: .local, serverURL: "http://192.168.1.20:3000")
        XCTAssertTrue(store.repository is LocalRepository)
        await store.load()
        XCTAssertNil(store.errorMessage)
        try await store.save(nil, newID: UUID(), input: APIClientTests.sampleInput())
        XCTAssertEqual(store.items.count, 1)

        store.configure(mode: .server, serverURL: "")
        XCTAssertNil(store.repository)
        await store.load()
        XCTAssertEqual(store.errorMessage, "Noch keine Serveradresse eingestellt (Tab „Einstellungen“).")

        store.configure(mode: .server, serverURL: "192.168.1.20:3000")
        XCTAssertTrue(store.repository is ServerRepository)

        store.configure(mode: .local, serverURL: "192.168.1.20:3000")
        await store.load()
        XCTAssertEqual(store.items.count, 1, "lokale Daten sind nach dem Zurückschalten noch da")
        XCTAssertEqual(opened, 1, "lokale Datenbank wird nur einmal geöffnet")
    }

    @MainActor
    func testLocalOpenErrorIsShownInsteadOfEmptyList() async {
        struct Broken: Error, LocalizedError { var errorDescription: String? { "Migration fehlgeschlagen" } }
        let store = ItemStore(openLocal: { throw Broken() })
        store.configure(mode: .local, serverURL: "")
        await store.load()
        XCTAssertEqual(store.errorMessage, "Die Daten auf diesem Gerät konnten nicht geöffnet werden: Migration fehlgeschlagen")
        do {
            try await store.save(nil, newID: UUID(), input: APIClientTests.sampleInput())
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Die Daten auf diesem Gerät konnten nicht geöffnet werden: Migration fehlgeschlagen")
        }
    }
}
