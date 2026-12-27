import XCTest
@testable import RaySignKit

final class SourceTests: TemporaryFolderTestCase {
    static func source(name: String = "Test Source", version: String = "2.0", identifier: String = "app.raysign.sample") -> Data {
        Data("""
        {
          // JSON5: comments and trailing commas are allowed
          "name": "\(name)", "subtitle": "Apps", "website": "https://example.com", "iconURL": "http://insecure.example.com/icon.png",
          "featuredApps": ["\(identifier)", "missing.app"],
          "apps": [{
            "name": "Sample", "bundleIdentifier": "\(identifier)", "developerName": "Ray", "localizedDescription": "First\\nSecond",
            "iconURL": "https://example.com/icon.png", "category": "utilities",
            "screenshots": [{"imageURL": "https://example.com/1.png", "width": 1}, "https://example.com/2.png"],
            "appPermissions": {"entitlements": ["aps-environment", {"name": "com.apple.developer.healthkit"}], "privacy": {"NSCameraUsageDescription": "Scan"}},
            "versions": [
              {"version": "\(version)", "buildVersion": "40", "date": "2026-05-01T10:00:00Z", "localizedDescription": "New", "downloadURL": "https://example.com/a.ipa", "size": 1000, "minOSVersion": "17.0"},
              {"version": "1.0", "date": "2025-01-02", "downloadURL": "https://example.com/b.ipa", "size": 900},
            ],
          }],
          "news": [{"title": "Hello", "identifier": "n1", "date": "2026-01-01", "appID": "\(identifier)"}, 5],
        }
        """.utf8)
    }

    func testCurrentFormat() throws {
        let catalog = try SourceParser.parse(Self.source())
        XCTAssertEqual(catalog.name, "Test Source")
        XCTAssertNil(catalog.iconURL, "Insecure addresses are dropped")
        XCTAssertEqual(catalog.featured, ["app.raysign.sample"])
        XCTAssertEqual(catalog.issues, [])
        XCTAssertEqual(catalog.news.map(\.id), ["n1"])
        let app = try XCTUnwrap(catalog.apps.first)
        XCTAssertEqual(app.versions.map(\.version), ["2.0", "1.0"])
        XCTAssertEqual(app.versions[0].build, "40")
        XCTAssertEqual(app.versions[0].date, ISO8601DateFormatter().date(from: "2026-05-01T10:00:00Z"))
        XCTAssertNotNil(app.versions[1].date)
        XCTAssertEqual(app.screenshots.count, 2)
        XCTAssertEqual(app.entitlements, ["aps-environment", "com.apple.developer.healthkit"])
        XCTAssertEqual(app.privacy, ["NSCameraUsageDescription": "Scan"])
        XCTAssertEqual(app.latest(for: try XCTUnwrap(AppVersion("16.4")))?.version, "1.0", "Versions this device can't run are skipped")
    }

    func testOlderSingleVersionFormat() throws {
        let catalog = try SourceParser.parse(Data("""
        {"name": "Old", "apps": [{"name": "A", "bundleIdentifier": "a.b", "version": "1.2", "versionDate": "2020-03-04T00:00:00.500Z",
         "versionDescription": "Notes", "downloadURL": "https://example.com/a.ipa", "size": 5, "screenshotURLs": ["https://example.com/1.png"]}]}
        """.utf8))
        let version = try XCTUnwrap(catalog.apps.first?.versions.first)
        XCTAssertEqual(version.version, "1.2")
        XCTAssertEqual(version.notes, "Notes")
        XCTAssertNotNil(version.date)
        XCTAssertEqual(catalog.apps[0].screenshots.count, 1)
    }

    func testBrokenEntriesAreReportedNotHidden() throws {
        let catalog = try SourceParser.parse(Data("""
        {"name": "Mixed", "apps": [
          {"name": "No identifier"}, 7, {"name": "Good", "bundleIdentifier": "good.app", "versions": [{"version": 3}, {"date": "x"}]},
          {"name": "Again", "bundleIdentifier": "good.app", "version": "1"}, {"name": "Empty", "bundleIdentifier": "empty.app"}
        ]}
        """.utf8))
        XCTAssertEqual(catalog.apps.map(\.bundleIdentifier), ["good.app", "empty.app"])
        XCTAssertEqual(catalog.apps[0].versions.map(\.version), ["3"])
        XCTAssertEqual(catalog.issues.count, 5)
    }

    func testMalformedSources() {
        assertThrows(SourceError.notJSON) { try SourceParser.parse(Data("<html></html>".utf8)) }
        assertThrows(SourceError.notJSON) { try SourceParser.parse(Data()) }
        assertThrows(SourceError.notASource("it has no top-level object")) { try SourceParser.parse(Data("[1]".utf8)) }
        assertThrows(SourceError.notASource("it has no name")) { try SourceParser.parse(Data("{}".utf8)) }
        assertThrows(SourceError.notASource("it has no app list")) { try SourceParser.parse(Data(#"{"name": "x", "apps": {}}"#.utf8)) }
    }

    func testDisguisedTextIsCleaned() throws {
        let catalog = try SourceParser.parse(Data("{\"name\": \" Safe\u{202E}\\u0007 name \", \"apps\": []}".utf8))
        XCTAssertEqual(catalog.name, "Safe name")
        let foreign = try SourceParser.parse(Data("{\"name\": \"Café — 日本\u{2066}\u{7F}\", \"apps\": []}".utf8))
        XCTAssertEqual(foreign.name, "Café — 日本")
    }

    // MARK: Addresses

    func testNormalizingAddresses() throws {
        for input in ["https://Example.com/apps.json", " example.com/apps.json\n", "HTTPS://example.com:443/apps.json#top",
                      "altstore://source?url=https://example.com/apps.json", "altstore://source?url=https%3A%2F%2Fexample.com%2Fapps.json"] {
            XCTAssertEqual(try SourceAddress.normalize(input).absoluteString, "https://example.com/apps.json", input)
        }
        assertThrows(SourceError.insecureURL) { try SourceAddress.normalize("http://example.com") }
        for input in ["", "nonsense", "ftp://example.com", "file:///etc/passwd", "https://user:secret@example.com"] {
            XCTAssertThrowsError(try SourceAddress.normalize(input), input)
        }
    }

    func testSplittingPastedText() {
        XCTAssertEqual(SourceAddress.split("a.com\n\nb.com, c.com\r\n a.com"), ["a.com", "b.com", "c.com"])
    }

    // MARK: Manager

    @MainActor
    func testAddingRefreshingAndRemoving() async throws {
        let layout = try StorageLayout(root: folder), server = FakeServer()
        server.set("https://a.com/s.json", .content(Self.source(name: "A"), etag: "v1"))
        let manager = SourceManager(layout: layout, loader: server)
        let record = try await manager.add("a.com/s.json")
        XCTAssertEqual(record.name, "A")
        await assertThrows(SourceError.alreadyAdded("A")) { try await manager.add("https://A.com/s.json") }

        // A restart shows the cached catalog and asks only whether it changed.
        let restarted = SourceManager(layout: layout, loader: server)
        await restarted.restored()
        XCTAssertEqual(restarted.catalogs[record.url]?.apps.count, 1)
        XCTAssertFalse(restarted.isRefreshing)
        server.set("https://a.com/s.json", .notModified)
        await restarted.refreshAll()
        XCTAssertEqual(server.lastETag, "v1")
        XCTAssertNil(restarted.sources[0].problem)

        // A failure is reported and keeps the older catalog.
        server.fail("https://a.com/s.json", SourceError.badStatus(500))
        await restarted.refreshAll()
        XCTAssertEqual(restarted.sources[0].problem, SourceError.badStatus(500).localizedDescription)
        XCTAssertEqual(restarted.catalogs[record.url]?.apps.count, 1)
        server.set("https://a.com/s.json", .content(Data("oops".utf8), etag: nil))
        await restarted.refreshAll()
        XCTAssertEqual(restarted.sources[0].problem, SourceError.notJSON.localizedDescription)
        XCTAssertNotNil(restarted.catalogs[record.url])

        server.set("https://a.com/s.json", .content(Self.source(name: "Renamed"), etag: "v2"))
        await restarted.refreshAll()
        XCTAssertEqual(restarted.sources[0].name, "Renamed")
        XCTAssertNil(restarted.sources[0].problem)
        XCTAssertFalse(restarted.isRefreshing)

        // Without a usable saved catalog, "not modified" would leave the source empty.
        for file in try FileManager.default.contentsOfDirectory(at: layout.catalogFolder, includingPropertiesForKeys: nil) { try Data("broken".utf8).write(to: file) }
        await SourceManager(layout: layout, loader: server).refreshAll()
        XCTAssertNil(server.lastETag)

        try restarted.remove(record.url)
        XCTAssertTrue(SourceManager(layout: layout, loader: server).sources.isEmpty)
    }

    @MainActor
    func testDiscoverPicksDownloadableAppsOnce() async throws {
        func source(_ apps: [(id: String, version: String)]) -> SourceResponse {
            let apps = apps.map { #"{"name": "\#($0.id)", "bundleIdentifier": "\#($0.id)", "versions": [\#($0.version)]}"# }
            return .content(Data(#"{"name": "S", "apps": [\#(apps.joined(separator: ","))]}"#.utf8), etag: nil)
        }
        let good = #"{"version": "1", "downloadURL": "https://a.com/a.ipa"}"#
        let server = FakeServer()
        server.set("https://a.com", source((0..<20).map { ("app\($0)", good) }))
        server.set("https://b.com", source([
            ("app0", good), ("paid", #"{"version": "1"}"#), ("future", #"{"version": "1", "downloadURL": "https://a.com/a.ipa", "minOSVersion": "99"}"#)
        ]))
        let manager = SourceManager(layout: try StorageLayout(root: folder), loader: server)
        try await manager.add("a.com")
        try await manager.add("b.com")
        XCTAssertEqual(manager.listedApps.count, 23)

        let system = try XCTUnwrap(AppVersion("18.0"))
        func pick(_ count: Int, seed: Int) -> [String] { manager.discover(count, seed: seed, osVersion: system).map(\.app.id) }
        XCTAssertEqual(pick(100, seed: 1).sorted(), (0..<20).map { "app\($0)" }.sorted())
        XCTAssertEqual(pick(5, seed: 1), pick(5, seed: 1))
        XCTAssertEqual(pick(5, seed: 1).count, 5)
        XCTAssertNotEqual(pick(20, seed: 1), pick(20, seed: 2))
    }

    @MainActor
    func testAFailedSourceIsNotAdded() async throws {
        let server = FakeServer()
        server.fail("https://down.com", SourceError.offline)
        let manager = SourceManager(layout: try StorageLayout(root: folder), loader: server)
        await assertThrows(SourceError.offline) { try await manager.add("down.com") }
        XCTAssertTrue(manager.sources.isEmpty)
    }

    // MARK: Loader

    func testLoaderHandlesServerAnswers() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let loader = SourceLoader(configuration: configuration)
        func load(_ path: String, etag: String? = nil) async throws -> SourceResponse {
            try await loader.load(try XCTUnwrap(URL(string: "https://stub.test/\(path)")), etag: etag)
        }
        let content = try await load("ok")
        XCTAssertEqual(content, .content(Data("body".utf8), etag: "tag"))
        let unchanged = try await load("304", etag: "tag")
        XCTAssertEqual(unchanged, .notModified)
        await assertThrows(SourceError.badStatus(404)) { try await load("404") }
        await assertThrows(SourceError.badStatus(503)) { try await load("503") }
        await assertThrows(SourceError.offline) { try await load("offline") }
        let large = try await load("large")
        XCTAssertEqual(large, .content(Data(count: 21 << 20), etag: nil))
        do { _ = try await load("timeout"); XCTFail("Must time out") } catch SourceError.unreachable {}
    }
}

final class FakeServer: SourceLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: Result<SourceResponse, SourceError>] = [:]
    private var etag: String?
    var lastETag: String? { lock.withLock { etag } }

    func set(_ url: String, _ response: SourceResponse) { lock.withLock { answers[url] = .success(response) } }
    func fail(_ url: String, _ error: SourceError) { lock.withLock { answers[url] = .failure(error) } }

    func load(_ url: URL, etag: String?) async throws -> SourceResponse {
        try lock.withLock {
            self.etag = etag
            return try (answers[url.absoluteString] ?? .failure(.badStatus(404))).get()
        }
    }
}

final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        func respond(_ status: Int, _ headers: [String: String] = [:], _ body: String = "") {
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        switch url.lastPathComponent {
        case "ok": respond(200, ["ETag": "tag"], "body")
        case "large": respond(200, [:], String(repeating: "\0", count: 21 << 20))
        case "offline": client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        case "timeout": client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        default: respond(Int(url.lastPathComponent) ?? 500)
        }
    }
}
