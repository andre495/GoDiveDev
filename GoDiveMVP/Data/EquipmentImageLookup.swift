import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Web image suggestions for a new or edited locker item.
///
/// Search uses the gear's manufacturer, model, and type. The chosen picture is
/// re-encoded to a local JPEG on **`EquipmentItem.equipmentPhoto`** — the remote URL is not stored.
enum EquipmentImageLookupError: Error, Equatable, Sendable {
    case invalidURL
    case unexpectedResponse
    case tooLarge
    case notAnImage
}

struct EquipmentImageLookupCandidate: Identifiable, Equatable, Sendable {
    var imageURL: URL
    var thumbnailURL: URL
    var title: String

    var id: String { imageURL.absoluteString }
}

nonisolated protocol EquipmentImageLookupTransport: Sendable {
    func responseData(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

enum EquipmentImageLookup: Sendable {
    nonisolated static let resultLimit = 3
    nonisolated static let lookupButtonAccessibilityIdentifier = "EquipmentForm.LookupImage"
    nonisolated static let lookupHintAccessibilityIdentifier = "EquipmentForm.LookupImageHint"
    nonisolated static let sheetAccessibilityIdentifier = "EquipmentImageLookup.Root"
    nonisolated static let cancelAccessibilityIdentifier = "EquipmentImageLookup.Cancel"

    nonisolated static let maximumSearchBytes = 1_500_000
    nonisolated static let maximumImageBytes = 8_000_000

    nonisolated static func resultAccessibilityIdentifier(index: Int) -> String {
        "EquipmentImageLookup.Result.\(index)"
    }

    /// Manufacturer and model must contain text. Any gear-type selection counts, including **Other**.
    nonisolated static func canSearch(
        manufacturer: String,
        model: String,
        gearType: EquipmentGearType
    ) -> Bool {
        searchQuery(manufacturer: manufacturer, model: model, gearType: gearType) != nil
    }

    /// Words sent to image search. **Other** is omitted so it does not crowd out the product name.
    nonisolated static func searchQuery(
        manufacturer: String,
        model: String,
        gearType: EquipmentGearType
    ) -> String? {
        let maker = normalizedTerm(manufacturer)
        let name = normalizedTerm(model)
        guard !maker.isEmpty, !name.isEmpty else { return nil }
        var parts = [maker, name]
        if gearType != .other {
            parts.append(gearType.displayName)
        }
        let query = parts.joined(separator: " ")
        guard !query.isEmpty else { return nil }
        return query
    }

    nonisolated static func allowsRemoteImageURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        return GoDiveRemoteURLPolicy.sanitizedCatalogImageURL(from: url.absoluteString) != nil
    }

    nonisolated static func searchPageRequest(query: String) -> URLRequest? {
        duckDuckGoRequest(
            path: "/",
            items: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "iax", value: "images"),
                URLQueryItem(name: "ia", value: "images"),
            ],
            accept: "text/html"
        )
    }

    nonisolated static func imageResultsRequest(query: String, vqd: String) -> URLRequest? {
        duckDuckGoRequest(
            path: "/i.js",
            items: [
                URLQueryItem(name: "l", value: "us-en"),
                URLQueryItem(name: "o", value: "json"),
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "vqd", value: vqd),
                URLQueryItem(name: "f", value: ",,,,,"),
                URLQueryItem(name: "p", value: "1"),
            ],
            accept: "application/json"
        )
    }

    nonisolated static func vqdToken(in html: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: #"vqd=["']?([0-9]+-[A-Za-z0-9_-]+)"#
        ) else {
            return nil
        }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let tokenRange = Range(match.range(at: 1), in: html)
        else {
            return nil
        }
        let token = String(html[tokenRange])
        guard (8 ... 128).contains(token.count) else { return nil }
        return token
    }

    nonisolated static func candidates(
        fromImageSearchJSON data: Data,
        limit: Int = resultLimit
    ) -> [EquipmentImageLookupCandidate] {
        guard let payload = try? JSONDecoder().decode(ImageSearchPayload.self, from: data) else {
            return []
        }
        var results: [EquipmentImageLookupCandidate] = []
        var seen = Set<String>()
        for item in payload.results ?? [] {
            guard results.count < limit else { break }
            guard let imageURL = sanitizedImageURL(item.image) else { continue }
            let key = imageURL.absoluteString
            guard seen.insert(key).inserted else { continue }
            let thumbnailURL = sanitizedImageURL(item.thumbnail) ?? imageURL
            results.append(
                EquipmentImageLookupCandidate(
                    imageURL: imageURL,
                    thumbnailURL: thumbnailURL,
                    title: displayTitle(item.title)
                )
            )
        }
        return results
    }

    nonisolated static func candidates(
        matching query: String,
        transport: any EquipmentImageLookupTransport,
        maximumSearchBytes: Int = maximumSearchBytes
    ) async throws -> [EquipmentImageLookupCandidate] {
        let trimmed = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !trimmed.isEmpty,
              trimmed.count <= 240,
              let pageRequest = searchPageRequest(query: trimmed),
              isDuckDuckGoRequest(pageRequest)
        else {
            throw EquipmentImageLookupError.invalidURL
        }
        let pageResponse = try await transport.responseData(for: pageRequest)
        let page = try validatedBody(pageResponse, maximumBytes: maximumSearchBytes)
        guard let html = String(data: page, encoding: .utf8),
              let vqd = vqdToken(in: html),
              let resultsRequest = imageResultsRequest(query: trimmed, vqd: vqd),
              isDuckDuckGoRequest(resultsRequest)
        else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        let resultsResponse = try await transport.responseData(for: resultsRequest)
        let json = try validatedBody(resultsResponse, maximumBytes: maximumSearchBytes)
        guard (try? JSONDecoder().decode(ImageSearchPayload.self, from: json)) != nil else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        return candidates(fromImageSearchJSON: json, limit: resultLimit)
    }

    nonisolated static func liveCandidates(matching query: String) async throws -> [EquipmentImageLookupCandidate] {
        let transport = EquipmentImageLookupURLSessionTransport()
        return try await candidates(matching: query, transport: transport)
    }

    nonisolated static func localJPEGData(
        from imageURL: URL,
        transport: any EquipmentImageLookupTransport,
        maximumImageBytes: Int = maximumImageBytes
    ) async throws -> Data {
        guard allowsRemoteImageURL(imageURL) else {
            throw EquipmentImageLookupError.invalidURL
        }
        var request = URLRequest(url: imageURL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, http) = try await transport.responseData(for: request)
        let body = try validatedBody((data, http), maximumBytes: maximumImageBytes)
        if let rawType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           rawType.hasPrefix("text/") || rawType.contains("html") {
            throw EquipmentImageLookupError.notAnImage
        }
        #if canImport(UIKit)
        guard let jpeg = EquipmentImageLookupPhotoEncoder.jpegData(from: body) else {
            throw EquipmentImageLookupError.notAnImage
        }
        return jpeg
        #else
        throw EquipmentImageLookupError.notAnImage
        #endif
    }

    nonisolated static func liveLocalJPEGData(from imageURL: URL) async throws -> Data {
        let transport = EquipmentImageLookupURLSessionTransport()
        return try await localJPEGData(from: imageURL, transport: transport)
    }

    // MARK: - Private

    private nonisolated static let browserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private nonisolated static let termLength = 80

    private nonisolated static func normalizedTerm(_ raw: String) -> String {
        let capped = GoDiveInputSanitization.trimmedAndCapped(raw, maxLength: termLength)
        return capped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private nonisolated static func displayTitle(_ raw: String?) -> String {
        let capped = GoDiveInputSanitization.trimmedAndCapped(raw ?? "", maxLength: 120)
        let title = capped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if title.isEmpty { return "Equipment photo" }
        return title
    }

    private nonisolated static func sanitizedImageURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        return GoDiveRemoteURLPolicy.sanitizedCatalogImageURL(from: raw)
    }

    private nonisolated static func duckDuckGoRequest(
        path: String,
        items: [URLQueryItem],
        accept: String
    ) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "duckduckgo.com"
        components.path = path
        components.queryItems = items
        guard let url = components.url, allowsRemoteImageURL(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://duckduckgo.com/", forHTTPHeaderField: "Referer")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    private nonisolated static func isDuckDuckGoRequest(_ request: URLRequest) -> Bool {
        guard let url = request.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "duckduckgo.com"
        else {
            return false
        }
        return allowsRemoteImageURL(url)
    }

    private nonisolated static func validatedBody(
        _ payload: (Data, HTTPURLResponse),
        maximumBytes: Int
    ) throws -> Data {
        let (data, http) = payload
        guard (200 ... 299).contains(http.statusCode) else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        guard data.count <= maximumBytes else {
            throw EquipmentImageLookupError.tooLarge
        }
        guard allowsRemoteImageURL(http.url) else {
            throw EquipmentImageLookupError.invalidURL
        }
        return data
    }
}

private nonisolated struct ImageSearchPayload: Decodable, Sendable {
    var results: [ImageSearchItem]?
}

private nonisolated struct ImageSearchItem: Decodable, Sendable {
    var image: String?
    var thumbnail: String?
    var title: String?
}

/// HTTPS public-host redirects only. Cancelling a redirect yields the 3xx response, which the client rejects.
final class EquipmentImageLookupRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard EquipmentImageLookup.allowsRemoteImageURL(request.url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

nonisolated struct EquipmentImageLookupURLSessionTransport: EquipmentImageLookupTransport {
    private let session: URLSession

    nonisolated init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        let delegate = EquipmentImageLookupRedirectDelegate()
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    nonisolated func responseData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard EquipmentImageLookup.allowsRemoteImageURL(request.url) else {
            throw EquipmentImageLookupError.invalidURL
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        return (data, http)
    }
}

enum EquipmentImageLookupPhotoEncoder: Sendable {
    /// Longest edge stored on the locker row. Keeps the SwiftData / CloudKit field small.
    nonisolated static let maxPixelEdge = 1200
    nonisolated static let maxByteCount = 500_000

    #if canImport(UIKit)
    nonisolated static func jpegData(from source: Data) -> Data? {
        guard let image = UIImage(data: source),
              image.size.width > 0,
              image.size.height > 0
        else {
            return nil
        }
        let normalized = GoDiveSharedMediaExport.normalizedSharePhotoImage(
            from: image,
            maxPixelEdge: maxPixelEdge
        )
        var quality: CGFloat = 0.82
        var encoded = normalized.jpegData(compressionQuality: quality)
        while let current = encoded, current.count > maxByteCount, quality > 0.42 {
            quality -= 0.08
            encoded = normalized.jpegData(compressionQuality: quality)
        }
        guard let encoded, !encoded.isEmpty, encoded.count <= maxByteCount else { return nil }
        return encoded
    }
    #endif
}
