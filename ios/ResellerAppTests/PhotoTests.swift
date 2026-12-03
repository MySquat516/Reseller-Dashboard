import ImageIO
import SQLiteData
import UniformTypeIdentifiers
import XCTest
@testable import ResellerApp

/// Reihenfolge der Schritte beim Speichern der Fotos und erneute Versuche (mit `FakeRepository`).
@MainActor
final class PhotoEditorTests: XCTestCase {
    private let key = ItemKey(id: UUID(), serverID: 1)

    private func newPhotos(_ count: Int) -> [PhotoEditor.NewPhoto] {
        (0..<count).map { _ in PhotoEditor.NewPhoto(jpeg: Data([0xFF, 0xD8]), preview: nil) }
    }

    private func image(_ name: String) -> ItemImage {
        ItemImage(id: UUID(), serverID: 1, url: name)
    }

    func testNothingChangedMeansNoCalls() async throws {
        let repository = FakeRepository()
        let editor = PhotoEditor(images: [image("a"), image("b")])
        XCTAssertFalse(editor.hasChanges)
        try await editor.save(to: key, using: repository)
        XCTAssertEqual(repository.photoCalls, [])
    }

    func testOrderOfStepsLikeTheWebApp() async throws {
        let repository = FakeRepository()
        let editor = PhotoEditor(images: [image("a"), image("b"), image("c")])
        editor.remove(atOffsets: [1])                       // b weg
        editor.add(newPhotos(1))                            // a, c, neu
        editor.move(fromOffsets: [1], toOffset: 0)          // c, a, neu
        XCTAssertTrue(editor.hasChanges)

        try await editor.save(to: key, using: repository)
        XCTAssertEqual(repository.photoCalls.count, 3)
        XCTAssertEqual(repository.photoCalls[0], "löschen b", "erst löschen")
        XCTAssertEqual(repository.photoCalls[1], "hochladen 1", "dann hochladen")
        XCTAssertTrue(repository.photoCalls[2].hasPrefix("ordnen c,a,"), "zuletzt die Reihenfolge: \(repository.photoCalls[2])")
        XCTAssertFalse(editor.hasChanges, "alles gespeichert")
        XCTAssertEqual(editor.photos.count, 3)
    }

    func testUploadsInBatchesOfFive() async throws {
        let repository = FakeRepository()
        let editor = PhotoEditor()
        editor.add(newPhotos(12))
        try await editor.save(to: key, using: repository)
        XCTAssertEqual(repository.uploadBatches, [5, 5, 2])
    }

    func testRetryAfterFailedBatchUploadsOnlyTheRest() async throws {
        let repository = FakeRepository()
        repository.failUploadOnBatch = 2
        let editor = PhotoEditor()
        editor.add(newPhotos(8))

        do {
            try await editor.save(to: key, using: repository)
            XCTFail("Fehler erwartet")
        } catch {}
        XCTAssertEqual(repository.uploadBatches, [5])
        let saved = editor.photos.filter { if case .saved = $0 { return true } else { return false } }
        XCTAssertEqual(saved.count, 5, "die ersten 5 gelten als gespeichert")
        XCTAssertTrue(editor.hasChanges)

        try await editor.save(to: key, using: repository)
        XCTAssertEqual(repository.uploadBatches, [5, 3])
        XCTAssertEqual(repository.photoCalls.last?.split(separator: ",").count, 8, "Reihenfolge mit allen 8 Fotos")
        XCTAssertFalse(editor.hasChanges)
    }

    func testAtMostSixtyPhotos() {
        let editor = PhotoEditor(images: (1...58).map { image("\($0)") })
        XCTAssertEqual(editor.remainingSlots, 2)
        XCTAssertEqual(editor.add(newPhotos(5)), 2)
        XCTAssertEqual(editor.photos.count, 60)
        XCTAssertEqual(editor.remainingSlots, 0)
    }

    func testRemovingANewPhotoDeletesNothing() async throws {
        let repository = FakeRepository()
        let editor = PhotoEditor()
        editor.add(newPhotos(1))
        editor.remove(atOffsets: [0])
        XCTAssertFalse(editor.hasChanges)
        try await editor.save(to: key, using: repository)
        XCTAssertEqual(repository.photoCalls, [])
    }
}

/// Aufbereitung: 1800 px, JPEG, Ausrichtung, HEIC.
final class ImageProcessingTests: XCTestCase {
    /// Erzeugt ein einfarbiges Bild im gewünschten Format, optional mit EXIF-Ausrichtung.
    private func makeImage(width: Int, height: Int, type: UTType = .png, orientation: Int? = nil) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw XCTSkip("\(type.identifier) kann hier nicht geschrieben werden")
        }
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw XCTSkip("\(type.identifier) kann hier nicht geschrieben werden")
        }
        return data as Data
    }

    private func size(of data: Data) throws -> (width: Int, height: Int, type: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (
            try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int),
            try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int),
            try XCTUnwrap(CGImageSourceGetType(source) as String?)
        )
    }

    func testLargeImageIsScaledTo1800LongEdgeAsJPEG() throws {
        let result = try ImageProcessing.jpegSync(from: try makeImage(width: 4000, height: 3000))
        let info = try size(of: result)
        XCTAssertEqual(info.width, 1800)
        XCTAssertEqual(info.height, 1350)
        XCTAssertEqual(info.type, UTType.jpeg.identifier)
        XCTAssertEqual(Array(result.prefix(3)), [0xFF, 0xD8, 0xFF])
    }

    func testSmallImageStaysSmall() throws {
        let info = try size(of: try ImageProcessing.jpegSync(from: try makeImage(width: 640, height: 480)))
        XCTAssertEqual(info.width, 640)
        XCTAssertEqual(info.height, 480)
    }

    func testOrientationIsApplied() throws {
        // EXIF 6: Kamera hochkant gehalten. Gespeichert 400 × 200, angezeigt 200 × 400.
        let result = try ImageProcessing.jpegSync(from: try makeImage(width: 400, height: 200, type: .jpeg, orientation: 6))
        let info = try size(of: result)
        XCTAssertEqual(info.width, 200)
        XCTAssertEqual(info.height, 400)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertNotEqual(properties?[kCGImagePropertyOrientation] as? Int, 6, "nicht doppelt gedreht")
    }

    func testHEICBecomesJPEG() throws {
        let heic = try makeImage(width: 2400, height: 1600, type: .heic)
        let info = try size(of: try ImageProcessing.jpegSync(from: heic))
        XCTAssertEqual(info.type, UTType.jpeg.identifier)
        XCTAssertEqual(info.width, 1800)
    }

    func testNoImageFails() {
        XCTAssertThrowsError(try ImageProcessing.jpegSync(from: Data("kein Bild".utf8)))
    }

    func testThumbnailIsSmall() throws {
        let thumbnail = try XCTUnwrap(ImageProcessing.thumbnail(from: try makeImage(width: 3000, height: 1500), maxPixel: 240))
        XCTAssertEqual(thumbnail.width, 240)
        XCTAssertEqual(thumbnail.height, 120)
    }
}

/// Fotos im lokalen Modus: Dateien im (temporären) Fotoordner und Zeilen in der Datenbank.
final class LocalPhotoTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fotos-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeRepository() throws -> LocalRepository {
        LocalRepository(database: try LocalDatabase.inMemory(), photosFolder: folder)
    }

    private func files() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    private func newItem(_ repository: LocalRepository) async throws -> ItemKey {
        var input = APIClientTests.sampleInput()
        input.title = "Jacke"
        return try await repository.createItem(id: UUID(), input)
    }

    func testAddWritesFilesAndRowsInOrder() async throws {
        let repository = try makeRepository()
        let key = try await newItem(repository)
        let first = try await repository.addImages(to: key, jpegs: [Data("1".utf8), Data("2".utf8)])
        let second = try await repository.addImages(to: key, jpegs: [Data("3".utf8)])

        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(first[0].url, first[0].id.uuidString.lowercased() + ".jpg", "Datei <UUID>.jpg")
        XCTAssertEqual(files(), Set((first + second).map(\.url)))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(second[0].url)), Data("3".utf8))

        let loaded = try await repository.loadItems()[0]
        XCTAssertEqual(loaded.images.map(\.id), (first + second).map(\.id), "neue Fotos hinten")
        XCTAssertEqual(repository.imageURL(loaded.images[0]), folder.appendingPathComponent(first[0].url))
    }

    func testReorder() async throws {
        let repository = try makeRepository()
        let key = try await newItem(repository)
        let images = try await repository.addImages(to: key, jpegs: [Data("1".utf8), Data("2".utf8), Data("3".utf8)])
        try await repository.reorderImages(of: key, [images[2], images[0], images[1]])
        let loaded = try await repository.loadItems()[0]
        XCTAssertEqual(loaded.images.map(\.id), [images[2].id, images[0].id, images[1].id])
    }

    func testDeleteImageRemovesRowAndFile() async throws {
        let repository = try makeRepository()
        let key = try await newItem(repository)
        let images = try await repository.addImages(to: key, jpegs: [Data("1".utf8), Data("2".utf8)])
        try await repository.deleteImage(images[0])
        XCTAssertEqual(files(), [images[1].url])
        let loaded = try await repository.loadItems()[0]
        XCTAssertEqual(loaded.images.map(\.id), [images[1].id])
        try await repository.deleteImage(images[0])   // schon weg: kein Fehler
    }

    func testDeleteItemRemovesItsFilesButNotOthers() async throws {
        let repository = try makeRepository()
        let gone = try await newItem(repository)
        let keep = try await newItem(repository)
        _ = try await repository.addImages(to: gone, jpegs: [Data("1".utf8), Data("2".utf8)])
        let kept = try await repository.addImages(to: keep, jpegs: [Data("3".utf8)])
        let loaded = try await repository.loadItems()
        let item = try XCTUnwrap(loaded.first { $0.id == gone.id })

        try await repository.deleteItem(item)
        XCTAssertEqual(files(), [kept[0].url])
    }

    func testFilesAreRemovedWhenRowsCannotBeSaved() async throws {
        let repository = try makeRepository()
        do {
            _ = try await repository.addImages(to: ItemKey(id: UUID()), jpegs: [Data("1".utf8)])
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Der Artikel wurde auf diesem Gerät nicht gefunden.")
        }
        XCTAssertEqual(files(), [], "keine Datei ohne Datenbankzeile")
    }

    func testAtMostSixtyPhotos() async throws {
        let repository = try makeRepository()
        let key = try await newItem(repository)
        _ = try await repository.addImages(to: key, jpegs: Array(repeating: Data("x".utf8), count: 59))
        do {
            _ = try await repository.addImages(to: key, jpegs: [Data("a".utf8), Data("b".utf8)])
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Höchstens 60 Fotos pro Artikel.")
        }
        XCTAssertEqual(files().count, 59)
    }

    func testPhotosChangeUpdatedAt() async throws {
        var repository = try makeRepository()
        repository.now = { Date(timeIntervalSince1970: 1_780_000_000) }
        let key = try await newItem(repository)
        repository.now = { Date(timeIntervalSince1970: 1_780_003_600) }
        _ = try await repository.addImages(to: key, jpegs: [Data("1".utf8)])
        let updatedAt = try await repository.database.read { db in
            try String.fetchOne(db, sql: "SELECT updated_at FROM items")
        }
        XCTAssertEqual(updatedAt, "2026-05-28 21:26:40")
    }
}
