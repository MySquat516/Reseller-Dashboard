import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Bereitet Fotos für beide Speicherorte gleich auf: Ausrichtung übernehmen, lange Kante höchstens 1800 px,
/// JPEG mit Qualität 0,85. HEIC wird dabei zu JPEG, damit die Webapp die Fotos auch in Chrome zeigt.
/// Kleinere Bilder werden nicht vergrößert. Metadaten (z. B. GPS-Ort) werden nicht übernommen.
enum ImageProcessing {
    static let maxLongEdge = 1800
    static let quality = 0.85

    enum Failure: LocalizedError {
        case unreadable
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Das Foto konnte nicht gelesen werden."
            case .encodingFailed: return "Das Foto konnte nicht umgewandelt werden."
            }
        }
    }

    /// Liest das Bild und verkleinert es so, dass die lange Kante höchstens `maxPixel` lang ist. Die Vorschau-Funktion
    /// von ImageIO dreht es dabei richtig herum (EXIF-Ausrichtung) und dekodiert gleich in der kleinen Größe.
    /// Als Größe die Originalgröße, wenn sie kleiner ist: So wird nichts vergrößert.
    private static func scaled(_ data: Data, maxPixel: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw Failure.unreadable
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixel, max(width, height))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure.unreadable
        }
        return image
    }

    /// Aufbereitetes JPEG und eine kleine Vorschau fürs Formular, beides außerhalb des Main Actors.
    static func prepare(_ data: Data) async throws -> (jpeg: Data, preview: CGImage?) {
        try await Task.detached(priority: .userInitiated) {
            let jpeg = try jpegSync(from: data)
            return (jpeg, thumbnail(from: jpeg, maxPixel: 240))
        }.value
    }

    /// Dekodiert ein Bild direkt in kleiner Größe (lange Kante höchstens `maxPixel`, richtig gedreht).
    /// Spart viel Speicher gegenüber dem vollen Bild, z. B. für Vorschaubilder in Listen.
    static func thumbnail(from data: Data, maxPixel: Int) -> CGImage? {
        try? scaled(data, maxPixel: maxPixel)
    }

    static func jpegSync(from data: Data, maxLongEdge: Int = maxLongEdge) throws -> Data {
        let image = try scaled(data, maxPixel: maxLongEdge)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
        return output as Data
    }
}
