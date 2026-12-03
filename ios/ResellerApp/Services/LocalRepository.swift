import Foundation
import SQLiteData

enum LocalStorageError: LocalizedError {
    case notFound
    case tooManyPhotos
    case write(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "Der Artikel wurde auf diesem Gerät nicht gefunden."
        case .tooManyPhotos: return "Höchstens \(PhotoEditor.maxCount) Fotos pro Artikel."
        case .write(let text): return "Speichern auf diesem Gerät fehlgeschlagen: \(text)"
        }
    }
}

/// Artikel nur auf diesem Gerät: SQLite-Datei (siehe `LocalDatabase`) und ein Fotoordner.
/// Jeder Schreibvorgang läuft in einer Transaktion und setzt `updated_at`.
struct LocalRepository: ItemRepository {
    let database: any DatabaseWriter
    /// Ordner für die Fotodateien (`<UUID>.jpg`).
    let photosFolder: URL
    /// Uhr für `created_at`/`updated_at`, in Tests austauschbar.
    var now: @Sendable () -> Date = { Date() }
    /// UserDefaults-Bereich für die Einstellungen, `nil` = Standard der App (in Tests ein eigener).
    var settingsSuite: String?

    static let settingsKey = "dashboardSettings"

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

    func createItem(id: UUID, _ input: ItemInput) async throws -> ItemKey {
        let stamp = Self.timestamp(now())
        try await write { db in
            if var existing = try ItemRecord.find(id).fetchOne(db) {
                // Wie auf dem Server: Gibt es die UUID schon, war es ein früherer Versuch desselben Formulars.
                Self.apply(input, to: &existing)
                existing.updatedAt = stamp
                try ItemRecord.update(existing).execute(db)
            } else {
                var record = ItemRecord(id: id)
                Self.apply(input, to: &record)
                record.createdAt = stamp
                record.updatedAt = stamp
                try ItemRecord.insert { record }.execute(db)
            }
        }
        return ItemKey(id: id)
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
        let filenames = try await write { db in
            let filenames = try ImageRecord.where { $0.itemID.eq(item.id) }.fetchAll(db).map(\.filename)
            // Die Bildzeilen gehen per ON DELETE CASCADE mit.
            try ItemRecord.find(item.id).delete().execute(db)
            return filenames
        }
        // Dateien erst nach dem erfolgreichen Löschen in der Datenbank entfernen.
        removeFiles(filenames)
    }

    // MARK: Fotos

    func addImages(to item: ItemKey, jpegs: [Data]) async throws -> [ItemImage] {
        guard !jpegs.isEmpty else { return [] }
        let new = jpegs.map { (id: UUID(), jpeg: $0) }
        let filenames = new.map { Self.filename(for: $0.id) }
        do {
            try FileManager.default.createDirectory(at: photosFolder, withIntermediateDirectories: true)
            for (photo, filename) in zip(new, filenames) {
                try photo.jpeg.write(to: photosFolder.appendingPathComponent(filename), options: .atomic)
            }
        } catch {
            removeFiles(filenames)
            throw LocalStorageError.write(error.localizedDescription)
        }
        let stamp = Self.timestamp(now())
        let ids = new.map(\.id)
        do {
            try await write { db in
                guard var record = try ItemRecord.find(item.id).fetchOne(db) else { throw LocalStorageError.notFound }
                let existing = try ImageRecord.where { $0.itemID.eq(item.id) }.fetchAll(db)
                guard existing.count + ids.count <= PhotoEditor.maxCount else { throw LocalStorageError.tooManyPhotos }
                let start = (existing.map(\.position).max() ?? 0) + 1
                for (offset, (id, filename)) in zip(ids, filenames).enumerated() {
                    let row = ImageRecord(id: id, itemID: item.id, filename: filename, position: start + offset)
                    try ImageRecord.insert { row }.execute(db)
                }
                record.updatedAt = stamp
                try ItemRecord.update(record).execute(db)
            }
        } catch {
            // Dateien ohne Datenbankzeile wieder entfernen.
            removeFiles(filenames)
            throw error
        }
        return zip(ids, filenames).map { ItemImage(id: $0, serverID: nil, url: $1) }
    }

    func deleteImage(_ image: ItemImage) async throws {
        let filename = try await write { db -> String? in
            guard let row = try ImageRecord.find(image.id).fetchOne(db) else { return nil }
            try ImageRecord.find(image.id).delete().execute(db)
            try Self.touch(row.itemID, at: Self.timestamp(now()), db)
            return row.filename
        }
        if let filename { removeFiles([filename]) }
    }

    func reorderImages(of item: ItemKey, _ order: [ItemImage]) async throws {
        let stamp = Self.timestamp(now())
        let ids = order.map(\.id)
        try await write { db in
            for (index, id) in ids.enumerated() {
                try ImageRecord
                    .where { $0.id.eq(id) && $0.itemID.eq(item.id) }
                    .update { $0.position = index + 1 }
                    .execute(db)
            }
            try Self.touch(item.id, at: stamp, db)
        }
    }

    func imageURL(_ image: ItemImage) -> URL? {
        // Lokal ist `url` der Dateiname im Fotoordner. Nur einfache Namen, keine Pfade.
        guard !image.url.isEmpty, !image.url.contains("/") else { return nil }
        return photosFolder.appendingPathComponent(image.url)
    }

    // MARK: Einstellungen

    // Auf dem Gerät in den UserDefaults. Mit Teil 3 (Umzug und Sicherungsdatei) kommen sie mit in die Sicherung.

    func loadSettings() async throws -> DashboardSettings {
        guard let data = settingsDefaults.data(forKey: Self.settingsKey) else { return DashboardSettings() }
        return (try? JSONDecoder().decode(DashboardSettings.self, from: data)) ?? DashboardSettings()
    }

    func saveSettings(_ settings: DashboardSettings) async throws -> DashboardSettings {
        settingsDefaults.set(try JSONEncoder().encode(settings), forKey: Self.settingsKey)
        return settings
    }

    private var settingsDefaults: UserDefaults {
        settingsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    // MARK: Intern

    /// Schreibt in einer Transaktion; Fehler der Datenbank (z. B. Speicher voll) werden zu einer lesbaren Meldung.
    private func write<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do {
            return try await database.write(body)
        } catch let error as LocalStorageError {
            throw error
        } catch {
            throw LocalStorageError.write(error.localizedDescription)
        }
    }

    /// Fotos ändern den Artikel: `updated_at` mitziehen (wichtig für den späteren Abgleich).
    private static func touch(_ itemID: UUID, at stamp: String, _ db: Database) throws {
        try ItemRecord.find(itemID).update { $0.updatedAt = stamp }.execute(db)
    }

    /// Entfernt Fotodateien; fehlende Dateien sind kein Fehler.
    private func removeFiles(_ filenames: [String]) {
        for name in filenames where !name.isEmpty && !name.contains("/") {
            try? FileManager.default.removeItem(at: photosFolder.appendingPathComponent(name))
        }
    }

    static func filename(for id: UUID) -> String {
        id.uuidString.lowercased() + ".jpg"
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
