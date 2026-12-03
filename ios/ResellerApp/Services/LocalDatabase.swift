import Foundation
import SQLiteData

/// Lokale Datenbank für den Modus „Auf diesem Gerät“: dieselben Tabellen und Spalten wie auf dem Server,
/// aber mit UUID als Primärschlüssel und zusätzlich `updated_at`.
///
/// Das Schema hält die Regeln für einen späteren iCloud-Abgleich mit SQLiteData ein: UUID-Schlüssel mit
/// `NOT NULL ON CONFLICT REPLACE`, keine weiteren eindeutigen Felder, Fremdschlüssel nur mit `ON DELETE CASCADE`.
enum LocalDatabase {
    static let fileName = "reseller.sqlite"

    /// Öffnet (und migriert) die Datei im Ordner Application Support der App.
    /// Schlägt die Migration fehl, wird die Datei nicht angefasst: Der Fehler wird angezeigt statt einer leeren Liste.
    static func open() throws -> any DatabaseWriter {
        let folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let database = try defaultDatabase(path: folder.appendingPathComponent(fileName).path)
        try migrate(database)
        return database
    }

    /// Datenbank im Arbeitsspeicher, für Tests.
    static func inMemory() throws -> any DatabaseWriter {
        let database = try DatabaseQueue()
        try migrate(database)
        return database
    }

    /// Eine Migration pro Schema-Änderung. Einmal ausgelieferte Migrationen werden nie mehr geändert.
    static func migrate(_ database: any DatabaseWriter) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Artikel und Bilder") { db in
            try db.execute(sql: """
                CREATE TABLE "items" (
                  "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (\(uuidSQL)),
                  "title" TEXT NOT NULL DEFAULT '',
                  "description" TEXT NOT NULL DEFAULT '',
                  "size" TEXT NOT NULL DEFAULT '',
                  "category" TEXT NOT NULL DEFAULT '',
                  "brand" TEXT NOT NULL DEFAULT '',
                  "condition" TEXT NOT NULL DEFAULT '',
                  "status" TEXT NOT NULL DEFAULT 'lager',
                  "purchase_price" REAL,
                  "purchase_date" TEXT,
                  "listing_price" REAL,
                  "listed_date" TEXT,
                  "sold_price" REAL,
                  "sold_date" TEXT,
                  "platform" TEXT NOT NULL DEFAULT '',
                  "buyer" TEXT NOT NULL DEFAULT '',
                  "payment_method" TEXT NOT NULL DEFAULT '',
                  "payment_status" TEXT NOT NULL DEFAULT 'offen',
                  "fees" REAL,
                  "shipping_cost" REAL,
                  "carrier" TEXT NOT NULL DEFAULT '',
                  "tracking_number" TEXT NOT NULL DEFAULT '',
                  "notes" TEXT NOT NULL DEFAULT '',
                  "created_at" TEXT NOT NULL DEFAULT (datetime('now')),
                  "updated_at" TEXT NOT NULL DEFAULT (datetime('now'))
                ) STRICT
                """)
            try db.execute(sql: """
                CREATE TABLE "images" (
                  "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (\(uuidSQL)),
                  "item_id" TEXT NOT NULL REFERENCES "items"("id") ON DELETE CASCADE,
                  "filename" TEXT NOT NULL DEFAULT '',
                  "position" INTEGER NOT NULL DEFAULT 0
                ) STRICT
                """)
            try db.execute(sql: #"CREATE INDEX "images_item_id" ON "images"("item_id")"#)
        }
        try migrator.migrate(database)
    }

    /// UUID v4 in Kleinbuchstaben, wie auf dem Server. Nur Rückfall: Die App vergibt die UUID sonst selbst.
    private static let uuidSQL = """
        lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))), 2) \
        || '-' || substr('89ab', 1 + (random() & 3), 1) || substr(lower(hex(randomblob(2))), 2) \
        || '-' || lower(hex(randomblob(6)))
        """
}

/// Zeile der Tabelle `items`.
@Table("items")
struct ItemRecord: Equatable {
    let id: UUID
    var title = ""
    var description = ""
    var size = ""
    var category = ""
    var brand = ""
    var condition = ""
    var status = ItemStatus.lager.rawValue
    @Column("purchase_price") var purchasePrice: Double?
    @Column("purchase_date") var purchaseDate: String?
    @Column("listing_price") var listingPrice: Double?
    @Column("listed_date") var listedDate: String?
    @Column("sold_price") var soldPrice: Double?
    @Column("sold_date") var soldDate: String?
    var platform = ""
    var buyer = ""
    @Column("payment_method") var paymentMethod = ""
    @Column("payment_status") var paymentStatus = "offen"
    var fees: Double?
    @Column("shipping_cost") var shippingCost: Double?
    var carrier = ""
    @Column("tracking_number") var trackingNumber = ""
    var notes = ""
    @Column("created_at") var createdAt = ""
    @Column("updated_at") var updatedAt = ""
}

/// Zeile der Tabelle `images`. `filename` ist der Dateiname im Fotoordner der App.
@Table("images")
struct ImageRecord: Equatable {
    let id: UUID
    @Column("item_id") var itemID: UUID
    var filename = ""
    var position = 0
}
