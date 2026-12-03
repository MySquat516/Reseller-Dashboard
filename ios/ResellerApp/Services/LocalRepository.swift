import Foundation
import SQLiteData

enum LocalStorageError: LocalizedError {
    case notFound
    case write(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "Der Artikel wurde auf diesem Gerät nicht gefunden."
        case .write(let text): return "Speichern auf diesem Gerät fehlgeschlagen: \(text)"
        }
    }
}

/// Artikel nur auf diesem Gerät: SQLite-Datei (siehe `LocalDatabase`) und ein Fotoordner.
/// Jeder Schreibvorgang läuft in einer Transaktion und setzt `updated_at`.
struct LocalRepository: ItemRepository {
    let database: any DatabaseWriter
    /// Ordner für die Fotodateien (`<UUID>.jpg`), kommt mit den Fotos.
    let photosFolder: URL
    /// Uhr für `created_at`/`updated_at`, in Tests austauschbar.
    var now: @Sendable () -> Date = { Date() }

    /// Die Datenbank der App im Ordner Application Support.
    static func openDefault() throws -> LocalRepository {
        let folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return LocalRepository(database: try LocalDatabase.open(), photosFolder: folder.appendingPathComponent("uploads"))
    }

    func loadItems() async throws -> [Item] {
        try await database.read { db in
            // Neueste zuerst wie auf dem Server; bei gleicher Sekunde der zuletzt angelegte zuerst.
            let records = try ItemRecord
                .order { ($0.createdAt.desc(), #sql("\"items\".\"rowid\" DESC", as: Int.self)) }
                .fetchAll(db)
            let images = try ImageRecord
                .order { ($0.position, #sql("\"images\".\"rowid\"", as: Int.self)) }
                .fetchAll(db)
            let byItem = Dictionary(grouping: images, by: \.itemID)
            return records.map { Self.item(from: $0, images: byItem[$0.id] ?? []) }
        }
    }

    func createItem(id: UUID, _ input: ItemInput) async throws {
        let stamp = Self.timestamp(now())
        var record = ItemRecord(id: id)
        Self.apply(input, to: &record)
        record.createdAt = stamp
        record.updatedAt = stamp
        try await write { db in
            try ItemRecord.insert { record }.execute(db)
        }
    }

    func updateItem(_ item: Item, _ input: ItemInput) async throws {
        let stamp = Self.timestamp(now())
        try await write { db in
            guard var record = try ItemRecord.find(item.id).fetchOne(db) else { throw LocalStorageError.notFound }
            Self.apply(input, to: &record)
            record.updatedAt = stamp
            try ItemRecord.update(record).execute(db)
        }
    }

    func deleteItem(_ item: Item) async throws {
        try await write { db in
            // Die Bildzeilen gehen per ON DELETE CASCADE mit.
            try ItemRecord.find(item.id).delete().execute(db)
        }
    }

    func imageURL(_ image: ItemImage) -> URL? {
        // Lokal ist `url` der Dateiname im Fotoordner. Nur einfache Namen, keine Pfade.
        guard !image.url.isEmpty, !image.url.contains("/") else { return nil }
        return photosFolder.appendingPathComponent(image.url)
    }

    // MARK: Intern

    /// Schreibt in einer Transaktion; Fehler der Datenbank (z. B. Speicher voll) werden zu einer lesbaren Meldung.
    private func write(_ body: @escaping @Sendable (Database) throws -> Void) async throws {
        do {
            try await database.write(body)
        } catch let error as LocalStorageError {
            throw error
        } catch {
            throw LocalStorageError.write(error.localizedDescription)
        }
    }

    static func apply(_ input: ItemInput, to record: inout ItemRecord) {
        record.title = input.title
        record.description = input.description
        record.size = input.size
        record.category = input.category
        record.brand = input.brand
        record.condition = input.condition
        record.status = input.status.rawValue
        record.purchasePrice = input.purchasePrice
        record.purchaseDate = input.purchaseDate
        record.listingPrice = input.listingPrice
        record.listedDate = input.listedDate
        record.soldPrice = input.soldPrice
        record.soldDate = input.soldDate
        record.platform = input.platform
        record.buyer = input.buyer
        record.paymentMethod = input.paymentMethod
        record.paymentStatus = input.paymentStatus
        record.fees = input.fees
        record.shippingCost = input.shippingCost
        record.carrier = input.carrier
        record.trackingNumber = input.trackingNumber
        record.notes = input.notes
    }

    static func item(from r: ItemRecord, images: [ImageRecord]) -> Item {
        Item(
            id: r.id,
            serverID: nil,
            title: r.title,
            description: r.description,
            size: r.size,
            category: r.category,
            brand: r.brand,
            condition: r.condition,
            status: ItemStatus(rawValue: r.status) ?? .lager,
            purchasePrice: r.purchasePrice,
            purchaseDate: r.purchaseDate,
            listingPrice: r.listingPrice,
            listedDate: r.listedDate,
            soldPrice: r.soldPrice,
            soldDate: r.soldDate,
            platform: r.platform,
            buyer: r.buyer,
            paymentMethod: r.paymentMethod,
            paymentStatus: r.paymentStatus,
            fees: r.fees,
            shippingCost: r.shippingCost,
            carrier: r.carrier,
            trackingNumber: r.trackingNumber,
            notes: r.notes,
            createdAt: r.createdAt,
            images: images.map { ItemImage(id: $0.id, serverID: nil, url: $0.filename) }
        )
    }

    /// Zeitstempel wie `datetime('now')` auf dem Server: „JJJJ-MM-TT HH:MM:SS“ in UTC.
    static func timestamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }
}
