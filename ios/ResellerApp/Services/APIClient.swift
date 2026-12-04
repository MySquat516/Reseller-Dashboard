import Foundation

enum APIError: LocalizedError {
    case cancelled
    case network(String)
    case server(String)
    case decoding
    /// Der Server liefert keine `uuid` (Version vor den UUIDs).
    case serverTooOld
    /// HTTP 409: Einen Artikel mit dieser UUID gibt es schon, `existingID` ist seine Nummer auf dem Server.
    case conflict(existingID: Int, message: String)
    /// HTTP 404, z. B. ein schon gelöschtes Foto.
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return nil
        case .network(let text): return text
        case .server(let text): return "Der Server meldet: \(text)"
        case .decoding: return "Die Antwort des Servers konnte nicht gelesen werden. Läuft auf dem Server die aktuelle Version?"
        case .serverTooOld: return "Der Server ist zu alt. Bitte aktualisieren."
        case .conflict(_, let text), .notFound(let text): return "Der Server meldet: \(text)"
        }
    }
}

private struct ServerError: Decodable {
    let error: String
    let id: Int?
}

/// Antwort auf `POST /api/items/:id/images` (der Server liefert zusätzlich `uploaded` und `ids`).
private struct UploadedImages: Decodable {
    let images: [ItemImage]
}

/// Antwort auf `POST /api/items`.
struct CreatedItem: Decodable, Equatable {
    let id: Int
    let uuid: UUID
}

/// Dünne Schicht über die REST-API des Reseller-Dashboards.
struct APIClient {
    let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession? = nil) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 12
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
    }

    /// Macht aus Eingaben wie „192.168.1.20:3000“ oder „http://server:3000/“ eine saubere Basis-URL.
    static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Macht aus „/uploads/abc.jpg“ eine vollständige Adresse.
    func absoluteURL(_ path: String) -> URL? {
        URL(string: baseURL.absoluteString + (path.hasPrefix("/") ? path : "/" + path))
    }

    // MARK: Artikel

    func fetchItems() async throws -> [Item] {
        let data = try await send("GET", "/api/items")
        return try decode([Item].self, from: data)
    }

    func createItem(_ input: ItemInput) async throws -> CreatedItem {
        let data = try await send("POST", "/api/items", body: try encode(input))
        return try decode(CreatedItem.self, from: data)
    }

    func updateItem(id: Int, _ input: ItemInput) async throws {
        _ = try await send("PUT", "/api/items/\(id)", body: try encode(input))
    }

    func deleteItem(id: Int) async throws {
        _ = try await send("DELETE", "/api/items/\(id)")
    }

    // MARK: Bilder

    /// Lädt JPEG-Fotos zu einem Artikel hoch (`POST /api/items/:id/images`, Feld `images`).
    /// Antwort in derselben Reihenfolge wie `jpegs`.
    func uploadImages(itemID: Int, jpegs: [Data]) async throws -> [ItemImage] {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        for (index, jpeg) in jpegs.enumerated() {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"images\"; filename=\"foto-\(index + 1).jpg\"\r\n".utf8))
            body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
            body.append(jpeg)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        let data = try await send("POST", "/api/items/\(itemID)/images", body: body,
                                  contentType: "multipart/form-data; boundary=\(boundary)", timeout: 120)
        let images = try decode(UploadedImages.self, from: data).images
        guard images.count == jpegs.count else { throw APIError.decoding }
        return images
    }

    func deleteImage(id: Int) async throws {
        _ = try await send("DELETE", "/api/images/\(id)")
    }

    /// Speichert die Reihenfolge der Bilder eines Artikels (`PUT /api/items/:id/images/order`).
    func setImageOrder(itemID: Int, imageIDs: [Int]) async throws {
        let body = try JSONEncoder().encode(["ids": imageIDs])
        _ = try await send("PUT", "/api/items/\(itemID)/images/order", body: body)
    }

    // MARK: Einstellungen

    /// Einstellungen fürs Dashboard (`GET /api/settings`), dieselben wie in der Webapp.
    func fetchSettings() async throws -> DashboardSettings {
        try decodeSettings(try await send("GET", "/api/settings"))
    }

    /// Speichert alle Werte (`PUT /api/settings`); der Server antwortet mit dem gespeicherten Stand.
    func saveSettings(_ settings: DashboardSettings) async throws -> DashboardSettings {
        try decodeSettings(try await send("PUT", "/api/settings", body: try JSONEncoder().encode(settings)))
    }

    /// Ohne `.convertFromSnakeCase`: `DashboardSettings` nennt die Schlüssel des Servers selbst.
    private func decodeSettings(_ data: Data) throws -> DashboardSettings {
        do {
            return try JSONDecoder().decode(DashboardSettings.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    // MARK: Intern

    private func encode(_ input: ItemInput) throws -> Data {
        try JSONEncoder().encode(input)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch DecodingError.keyNotFound(let key, _) where key.stringValue == "uuid" {
            throw APIError.serverTooOld
        } catch {
            throw APIError.decoding
        }
    }

    private func send(_ method: String, _ path: String, body: Data? = nil,
                      contentType: String = "application/json", timeout: TimeInterval? = nil) async throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw APIError.network("Die Serveradresse ist ungültig.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.network("Ungültige Antwort vom Server.")
            }
            guard (200..<300).contains(http.statusCode) else {
                let body = try? JSONDecoder().decode(ServerError.self, from: data)
                let message = body?.error ?? "HTTP \(http.statusCode)"
                if http.statusCode == 409, let existingID = body?.id {
                    throw APIError.conflict(existingID: existingID, message: message)
                }
                if http.statusCode == 404 { throw APIError.notFound(message) }
                throw APIError.server(message)
            }
            return data
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw APIError.cancelled
        } catch let error as URLError {
            throw Self.map(error)
        } catch {
            throw APIError.network(error.localizedDescription)
        }
    }

    private static func map(_ error: URLError) -> APIError {
        switch error.code {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .network("Zeitüberschreitung. Ist der Server an und das VPN verbunden?")
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return .network("Der Server ist nicht erreichbar. Ist das VPN verbunden und die Adresse richtig?")
        case .appTransportSecurityRequiresSecureConnection:
            return .network("iOS blockiert die unverschlüsselte Verbindung (HTTP).")
        default:
            return .network(error.localizedDescription)
        }
    }
}
