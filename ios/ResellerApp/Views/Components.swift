import SwiftUI

struct StatusBadge: View {
    let status: ItemStatus

    var body: some View {
        Text(status.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(status.color)
            .overlay(
                Capsule().strokeBorder(
                    status.color,
                    style: StrokeStyle(lineWidth: 1, dash: status == .zuVersenden ? [3, 2] : [])
                )
            )
    }
}

struct Thumbnail: View {
    let url: URL?
    var size: CGFloat = 60

    var body: some View {
        PhotoView(url: url, maxPixel: Int(size * 3))
            .frame(width: size, height: size)
            .background(Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Zeigt ein Foto vom Server (`http…`) oder aus dem Fotoordner auf dem Gerät (`file:`).
/// Es wird gleich in der nötigen Größe dekodiert (`maxPixel`, lange Kante in Pixeln) und zwischengespeichert.
struct PhotoView: View {
    let url: URL?
    var maxPixel = 600
    var contentMode: ContentMode = .fill

    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        // Color.clear nimmt genau den angebotenen Platz; ein Foto mit .fill ragt darüber hinaus, ohne das Layout zu
        // verschieben (abschneiden macht der Aufrufer).
        Color.clear
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else if failed || url == nil {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { return }
        failed = false
        if let cached = PhotoCache.image(url, maxPixel) {
            image = cached
            return
        }
        image = nil
        do {
            let maxPixel = maxPixel
            let loaded = try await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let data: Data
                if url.isFileURL {
                    data = try Data(contentsOf: url)
                } else {
                    let (body, response) = try await URLSession.shared.data(from: url)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                    data = body
                }
                return ImageProcessing.thumbnail(from: data, maxPixel: maxPixel)
            }.value
            guard !Task.isCancelled else { return }
            if let loaded {
                PhotoCache.store(loaded, url, maxPixel)
                image = loaded
            } else {
                failed = true
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// Zwischenspeicher für dekodierte Fotos; iOS leert ihn selbst, wenn der Speicher knapp wird.
private enum PhotoCache {
    private final class Entry {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 300
        return cache
    }()

    static func image(_ url: URL, _ maxPixel: Int) -> CGImage? {
        cache.object(forKey: key(url, maxPixel))?.image
    }

    static func store(_ image: CGImage, _ url: URL, _ maxPixel: Int) {
        cache.setObject(Entry(image), forKey: key(url, maxPixel))
    }

    private static func key(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(maxPixel)|\(url.absoluteString)" as NSString
    }
}

/// Optionales Datum: „Setzen“ legt heute an, das Kreuz entfernt es wieder.
struct OptionalDateField: View {
    let title: String
    @Binding var date: Date?

    var body: some View {
        if let current = date {
            HStack {
                DatePicker(
                    title,
                    selection: Binding(get: { current }, set: { date = $0 }),
                    displayedComponents: .date
                )
                Button {
                    date = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title) entfernen")
            }
        } else {
            Button {
                date = Date()
            } label: {
                LabeledContent(title) {
                    Text("Setzen").foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
        }
    }
}
