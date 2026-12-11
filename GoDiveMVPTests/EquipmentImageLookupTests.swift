import Foundation
import Testing
#if os(iOS)
import UIKit
#endif
@testable import GoDiveMVP

struct EquipmentImageLookupTests {

    @Test func canSearch_requiresManufacturerAndModel() {
        #expect(
            !EquipmentImageLookup.canSearch(manufacturer: "  ", model: "MK25", gearType: .regulator)
        )
        #expect(
            !EquipmentImageLookup.canSearch(manufacturer: "Scubapro", model: "\n", gearType: .regulator)
        )
        #expect(
            !EquipmentImageLookup.canSearch(manufacturer: "\u{0001}", model: "XTX", gearType: .bcd)
        )
        #expect(
            EquipmentImageLookup.canSearch(manufacturer: " Scubapro ", model: " MK25 ", gearType: .other)
        )
    }

    @Test func searchQuery_usesGearTypeAndDropsOther() {
        #expect(
            EquipmentImageLookup.searchQuery(
                manufacturer: "  Scubapro  ",
                model: "MK25",
                gearType: .regulator
            ) == "Scubapro MK25 Regulator"
        )
        #expect(
            EquipmentImageLookup.searchQuery(
                manufacturer: "Cressi",
                model: "  Calibro   Pro  ",
                gearType: .mask
            ) == "Cressi Calibro Pro Mask"
        )
        #expect(
            EquipmentImageLookup.searchQuery(
                manufacturer: "Scubapro",
                model: "Jet Fin",
                gearType: .other
            ) == "Scubapro Jet Fin"
        )

        let longName = String(repeating: "A", count: 100)
        #expect(
            EquipmentImageLookup.searchQuery(
                manufacturer: longName,
                model: "XTX",
                gearType: .regulator
            ) == String(repeating: "A", count: 80) + " XTX Regulator"
        )
    }

    @Test func formLookup_staysOffUntilManufacturerAndModel() {
        var form = EquipmentItemFormValues()
        form.gearType = .fins
        #expect(!form.canLookupEquipmentImage)
        form.manufacturer = "Apeks"
        #expect(!form.canLookupEquipmentImage)
        form.model = "RK3"
        #expect(form.canLookupEquipmentImage)
        #expect(
            EquipmentImageLookup.searchQuery(
                manufacturer: form.manufacturer,
                model: form.model,
                gearType: form.gearType
            ) == "Apeks RK3 Fins"
        )
    }

    @Test func searchPageRequest_encodesQueryOnDuckDuckGo() throws {
        let request = try #require(EquipmentImageLookup.searchPageRequest(query: "Apeks XTX & DS4"))
        let url = try #require(request.url)
        #expect(url.scheme == "https")
        #expect(url.host == "duckduckgo.com")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "q" }?.value == "Apeks XTX & DS4")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://duckduckgo.com/")
    }

    @Test func imageResultsRequest_includesVQD() throws {
        let request = try #require(
            EquipmentImageLookup.imageResultsRequest(query: "Apeks XTX Regulator", vqd: "4-12345678")
        )
        let url = try #require(request.url)
        #expect(url.path == "/i.js")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "vqd" }?.value == "4-12345678")
        #expect(items?.first { $0.name == "q" }?.value == "Apeks XTX Regulator")
    }

    @Test func vqdToken_readsQuotedAndBareTokens() {
        #expect(
            EquipmentImageLookup.vqdToken(in: #"<script>vqd="4-1234567890123";</script>"#)
                == "4-1234567890123"
        )
        #expect(EquipmentImageLookup.vqdToken(in: "noise vqd=4-12345678&ia=images") == "4-12345678")
        #expect(EquipmentImageLookup.vqdToken(in: "vqd=\"1-2\"") == nil)
        #expect(EquipmentImageLookup.vqdToken(in: "<html>no token</html>") == nil)
    }

    @Test func candidates_keepThreeSafeImages() throws {
        let json = """
        {"results":[
          {"image":"http://insecure.example/a.jpg","thumbnail":"https://cdn.example/a.jpg","title":"Skip HTTP"},
          {"image":"https://user:pass@cdn.example/b.jpg","thumbnail":"https://cdn.example/b.jpg","title":"Skip creds"},
          {"image":"https://cdn.example/one.jpg","thumbnail":"https://127.0.0.1/t.jpg","title":"  MK25\\u0001 photo  "},
          {"image":"https://cdn.example/one.jpg","thumbnail":"https://cdn.example/dup.jpg","title":"Duplicate"},
          {"image":"https://localhost/c.jpg","thumbnail":"https://cdn.example/c.jpg","title":"Skip local"},
          {"image":"https://cdn.example/two.jpg","thumbnail":"https://images.example/two.jpg","title":"   "},
          {"image":"https://cdn.example/three.jpg","thumbnail":"https://images.example/three.jpg","title":"Three"},
          {"image":"https://cdn.example/four.jpg","thumbnail":"https://images.example/four.jpg","title":"Four"}
        ]}
        """
        let data = try #require(json.data(using: .utf8))
        let results = EquipmentImageLookup.candidates(fromImageSearchJSON: data)
        #expect(results.count == 3)
        #expect(results[0].imageURL.absoluteString == "https://cdn.example/one.jpg")
        #expect(results[0].thumbnailURL == results[0].imageURL)
        #expect(results[0].title == "MK25 photo")
        #expect(results[1].title == "Equipment photo")
        #expect(results[1].thumbnailURL.host == "images.example")
        #expect(results[2].title == "Three")
        #expect(EquipmentImageLookup.candidates(fromImageSearchJSON: Data("[]".utf8)).isEmpty)
        #expect(EquipmentImageLookup.candidates(fromImageSearchJSON: Data(#"{"results":[]}"#.utf8)).isEmpty)
    }

    @Test func allowsRemoteImageURL_rejectsUnsafeHosts() {
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "https://cdn.example/a.jpg")) == true)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "https://duckduckgo.com/")) == true)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "http://cdn.example/a.jpg")) == false)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "https://127.0.0.1/a.jpg")) == false)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "https://localhost/a.jpg")) == false)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "file:///tmp/a.jpg")) == false)
        #expect(EquipmentImageLookup.allowsRemoteImageURL(URL(string: "https://user:pass@cdn.example/a.jpg")) == false)
    }

    @Test func candidatesMatching_usesTokenAndReturnsThree() async throws {
        let token = "4-1234567890123"
        let html = Data(#"<html>vqd="\#(token)"</html>"#.utf8)
        let json = Data(
            #"{"results":[{"image":"https://cdn.example/one.jpg","thumbnail":"https://images.example/one.jpg","title":"One"},{"image":"https://cdn.example/two.jpg","thumbnail":"https://images.example/two.jpg","title":"Two"},{"image":"http://insecure.example/x.jpg","thumbnail":"https://images.example/x.jpg","title":"Skip"},{"image":"https://cdn.example/three.jpg","thumbnail":"https://images.example/three.jpg","title":"Three"},{"image":"https://cdn.example/four.jpg","thumbnail":"https://images.example/four.jpg","title":"Four"}]}"#.utf8
        )
        let transport = SearchScriptTransport(html: html, json: json, expectedVQD: token)
        let results = try await EquipmentImageLookup.candidates(
            matching: "Scubapro MK25 Regulator",
            transport: transport
        )
        #expect(results.map(\.title) == ["One", "Two", "Three"])
    }

    @Test func candidatesMatching_rejectsMissingTokenAndOversizedPage() async throws {
        let html = Data("<html>no token</html>".utf8)
        await #expect(throws: EquipmentImageLookupError.unexpectedResponse) {
            try await EquipmentImageLookup.candidates(
                matching: "Apeks XTX",
                transport: FixedBodyTransport(body: html)
            )
        }
        await #expect(throws: EquipmentImageLookupError.tooLarge) {
            try await EquipmentImageLookup.candidates(
                matching: "Apeks XTX",
                transport: FixedBodyTransport(body: Data(repeating: 0x61, count: 32)),
                maximumSearchBytes: 8
            )
        }
        await #expect(throws: EquipmentImageLookupError.unexpectedResponse) {
            try await EquipmentImageLookup.candidates(
                matching: "Apeks XTX",
                transport: FixedBodyTransport(body: html, statusCode: 503)
            )
        }
    }

    @Test func localJPEGData_rejectsUnsafeURLWithoutFetching() async {
        let transport = ExplodingTransport()
        await #expect(throws: EquipmentImageLookupError.invalidURL) {
            try await EquipmentImageLookup.localJPEGData(
                from: try #require(URL(string: "http://cdn.example/a.jpg")),
                transport: transport
            )
        }
        await #expect(throws: EquipmentImageLookupError.invalidURL) {
            try await EquipmentImageLookup.localJPEGData(
                from: try #require(URL(string: "https://127.0.0.1/a.jpg")),
                transport: transport
            )
        }
    }

    @Test func localJPEGData_rejectsHTMLAndOversizedBodies() async throws {
        let url = try #require(URL(string: "https://cdn.example/gear.jpg"))
        await #expect(throws: EquipmentImageLookupError.notAnImage) {
            try await EquipmentImageLookup.localJPEGData(
                from: url,
                transport: FixedBodyTransport(
                    body: Data("<html>nope</html>".utf8),
                    headers: ["Content-Type": "text/html; charset=utf-8"]
                )
            )
        }
        await #expect(throws: EquipmentImageLookupError.tooLarge) {
            try await EquipmentImageLookup.localJPEGData(
                from: url,
                transport: FixedBodyTransport(body: Data(repeating: 0xFF, count: 32)),
                maximumImageBytes: 8
            )
        }
    }

    #if os(iOS)
    @Test func localJPEGData_storesReencodedJPEG() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8))
        let image = renderer.image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        let png = try #require(image.pngData())
        let url = try #require(URL(string: "https://cdn.example/gear.png"))
        let jpeg = try await EquipmentImageLookup.localJPEGData(
            from: url,
            transport: FixedBodyTransport(body: png, headers: ["Content-Type": "image/png"])
        )
        #expect(jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
        #expect(jpeg.count <= EquipmentImageLookupPhotoEncoder.maxByteCount)
    }
    #endif
}

private nonisolated struct FixedBodyTransport: EquipmentImageLookupTransport {
    let body: Data
    let statusCode: Int
    let headers: [String: String]

    init(body: Data, statusCode: Int = 200, headers: [String: String] = [:]) {
        self.body = body
        self.statusCode = statusCode
        self.headers = headers
    }

    nonisolated func responseData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(string: "https://duckduckgo.com/")!
        guard let http = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: headers
        ) else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        return (body, http)
    }
}

private nonisolated struct ExplodingTransport: EquipmentImageLookupTransport {
    nonisolated func responseData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw EquipmentImageLookupError.unexpectedResponse
    }
}

private nonisolated struct SearchScriptTransport: EquipmentImageLookupTransport {
    let html: Data
    let json: Data
    let expectedVQD: String

    nonisolated func responseData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url,
              url.scheme == "https",
              url.host == "duckduckgo.com"
        else {
            throw EquipmentImageLookupError.invalidURL
        }
        let body: Data
        if url.path == "/i.js" {
            let vqd = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first { $0.name == "vqd" }?
                .value
            guard vqd == expectedVQD else { throw EquipmentImageLookupError.unexpectedResponse }
            body = json
        } else if url.path == "/" {
            body = html
        } else {
            throw EquipmentImageLookupError.invalidURL
        }
        guard let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw EquipmentImageLookupError.unexpectedResponse
        }
        return (body, http)
    }
}
