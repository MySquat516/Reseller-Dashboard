import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// Die Fotos im Formular: hinzufügen, entfernen, sortieren. Das erste Foto ist das Titelbild.
///
/// Gespeichert wird erst zusammen mit dem Artikel, wie in der Web-App: erst entfernte Fotos löschen, dann neue in
/// Paketen zu je `batchSize` hochladen, zuletzt die Reihenfolge speichern. Jeder erfolgreiche Schritt wird sofort
/// übernommen (hochgeladene Fotos gelten danach als gespeichert). Bricht etwas ab, macht ein erneuter Aufruf von
/// `save` nur noch den Rest.
@MainActor
@Observable
final class PhotoEditor {
    static let maxCount = 60
    static let batchSize = 5

    /// Ein ausgewähltes, schon aufbereitetes Foto, das noch nicht gespeichert ist.
    struct NewPhoto: Identifiable {
        let id = UUID()
        let jpeg: Data
        /// Kleine Vorschau fürs Formular (das volle Bild würde bei vielen Fotos zu viel Speicher brauchen).
        let preview: CGImage?
    }

    enum Photo: Identifiable {
        case saved(ItemImage)
        case new(NewPhoto)

        var id: UUID {
            switch self {
            case .saved(let image): return image.id
            case .new(let photo): return photo.id
            }
        }
    }

    private(set) var photos: [Photo]
    /// Gespeicherte Fotos, die beim nächsten Speichern gelöscht werden.
    private(set) var removed: [ItemImage] = []
    private var orderNeedsSaving = false

    init(images: [ItemImage] = []) {
        photos = images.map(Photo.saved)
    }

    var remainingSlots: Int { max(0, Self.maxCount - photos.count) }

    var hasChanges: Bool {
        !removed.isEmpty || orderNeedsSaving || photos.contains { if case .new = $0 { return true } else { return false } }
    }

    /// Hängt neue Fotos hinten an, höchstens bis `maxCount`. Gibt zurück, wie viele übernommen wurden.
    @discardableResult
    func add(_ newPhotos: [NewPhoto]) -> Int {
        let accepted = newPhotos.prefix(remainingSlots)
        photos.append(contentsOf: accepted.map(Photo.new))
        return accepted.count
    }

    func remove(atOffsets offsets: IndexSet) {
        for index in offsets {
            if case .saved(let image) = photos[index] { removed.append(image) }
        }
        photos.remove(atOffsets: offsets)
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        photos.move(fromOffsets: source, toOffset: destination)
        orderNeedsSaving = true
    }

    /// Wendet die Änderungen für den Artikel `item` an.
    func save(to item: ItemKey, using repository: any ItemRepository) async throws {
        var changed = false

        while let image = removed.first {
            try await repository.deleteImage(image)
            removed.removeFirst()
            changed = true
        }

        while true {
            let batch = Array(newPhotos.prefix(Self.batchSize))
            guard !batch.isEmpty else { break }
            let uploaded = try await repository.addImages(to: item, jpegs: batch.map(\.jpeg))
            guard uploaded.count == batch.count else {
                throw APIError.network("Es wurden nicht alle Fotos gespeichert.")
            }
            for (photo, image) in zip(batch, uploaded) {
                if let index = photos.firstIndex(where: { $0.id == photo.id }) {
                    photos[index] = .saved(image)
                }
            }
            changed = true
        }

        // Neue Fotos landen hinten. Wurde etwas verschoben, entfernt oder hinzugefügt (auch bei einem früheren,
        // abgebrochenen Versuch), die ganze Reihenfolge speichern.
        if changed || orderNeedsSaving {
            orderNeedsSaving = true
            try await repository.reorderImages(of: item, savedImages)
            orderNeedsSaving = false
        }
    }

    private var newPhotos: [NewPhoto] {
        photos.compactMap { if case .new(let photo) = $0 { return photo } else { return nil } }
    }

    private var savedImages: [ItemImage] {
        photos.compactMap { if case .saved(let image) = $0 { return image } else { return nil } }
    }
}

/// Der Artikel ist gespeichert, die Fotos aber noch nicht vollständig.
struct PhotosNotSavedError: LocalizedError {
    let reason: String

    var errorDescription: String? {
        "Der Artikel ist gespeichert, die Fotos aber noch nicht alle. \(reason)"
    }
}
