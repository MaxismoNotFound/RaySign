import XCTest
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
@testable import RaySignKit

final class InstallTests: TemporaryFolderTestCase {
    private let metadata = AppMetadata(bundleIdentifier: "app.raysign.sample", name: "A & B", version: "1.2", build: "3", minimumOSVersion: nil, executable: "Sample")

    func testReadingTheProgressOfIOS() {
        var progress = SystemInstallProgress()
        XCTAssertEqual(progress.read(nil), .unknown)
        XCTAssertEqual(progress.read(1), .unknown, "An older installation")
        XCTAssertEqual(progress.read(0.3), .installing(0), "Still fetching")
        guard case .installing(let half) = progress.read(0.75) else { return XCTFail("Must be installing") }
        XCTAssertEqual(half, 0.5, accuracy: 0.001)
        XCTAssertEqual(progress.read(0.7), .installing(half), "Never backwards")
        XCTAssertEqual(progress.read(nil), .installing(half), "One gap is no end")
        XCTAssertEqual(progress.read(0.95), .installing(1))
        XCTAssertEqual(progress.read(0), .installing(1))
        XCTAssertEqual(progress.read(nil), .ended)
    }

    /// iOS reports nothing for a moment between fetching an app and installing it.
    func testAPauseBeforeInstallingIsNoEnd() {
        var progress = SystemInstallProgress()
        XCTAssertEqual(progress.read(0.6), .installing(0))
        for _ in 0..<5 { XCTAssertEqual(progress.read(nil), .installing(0)) }
        XCTAssertNotEqual(progress.read(0.7), .installing(0))

        var small = SystemInstallProgress()
        XCTAssertEqual(small.read(0.5), .installing(0))
        XCTAssertTrue((0..<30).contains { _ in small.read(nil) == .ended }, "A small app can be done between two readings")
    }

    func testServesTheIPAAndTheSafariPage() async throws {
        let content = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let finished = expectation(description: "The whole IPA was sent")
        let install = try AppInstall(ipa: write(content, "app.ipa"), app: metadata) { if $0 == 1 { finished.fulfill() } }
        defer { install.stop() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let manifest = try XCTUnwrap(query(install.installerURL, "url").flatMap(URL.init(string:)))
        let package = try XCTUnwrap(query(manifest, "fetchurl").flatMap(URL.init(string:)))
        XCTAssertEqual(package.host, "127.0.0.1", "The app must not leave this device")
        let (body, _) = try await session.data(from: package)
        XCTAssertEqual(body, content)
        await fulfillment(of: [finished], timeout: 10)

        var partial = URLRequest(url: package)
        partial.setValue("bytes=300000-300009", forHTTPHeaderField: "Range")
        let (piece, response) = try await session.data(for: partial)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(piece, content[300_000..<300_010])

        let page = String(decoding: try await session.data(from: install.safariURL).0, as: UTF8.self)
        XCTAssertTrue(page.contains(install.installerURL.absoluteString.replacingOccurrences(of: "&", with: "&amp;")))
        XCTAssertTrue(page.contains("location.href ="), "The page starts the installation by itself")

        let (_, missing) = try await session.data(from: package.deletingLastPathComponent().appendingPathComponent("other"))
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// iOS reads slower than the server writes. Closing too early would cut off the end of the app.
    func testASlowReaderGetsEverything() async throws {
        let content = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let events = EventLog()
        let install = try AppInstall(ipa: write(content, "app.ipa"), app: metadata, onProgress: { _ in }, onEvent: { events.add($0) })
        defer { install.stop() }
        let package = install.safariURL.deletingLastPathComponent().appendingPathComponent("app.ipa")

        let client = try connect(package)
        defer { close(client) }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        var received = Data(), piece = [UInt8](repeating: 0, count: 64 << 10)
        while case let count = recv(client, &piece, piece.count, 0), count > 0 {
            received.append(contentsOf: piece[..<count])
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        let end = try XCTUnwrap(received.range(of: Data("\r\n\r\n".utf8)))
        XCTAssertEqual(received[end.upperBound...].count, content.count)
        XCTAssertTrue(received[end.upperBound...].elementsEqual(content))
        XCTAssertTrue(events.lines.contains { $0.hasPrefix("GET app.ipa whole file → 200 OK") }, "\(events.lines)")
        XCTAssertFalse(events.lines.joined().contains(package.deletingLastPathComponent().lastPathComponent), "The folder stays secret")
    }

    /// Several parts at once, while another connection does nothing.
    func testPartsInAnyOrderCountOnce() async throws {
        let content = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let finished = expectation(description: "Every byte was sent")
        let progress = EventLog()
        let install = try AppInstall(ipa: write(content, "app.ipa"), app: metadata) { sent in
            progress.add("\(sent)")
            if sent == 1 { finished.fulfill() }
        }
        defer { install.stop() }
        let package = install.safariURL.deletingLastPathComponent().appendingPathComponent("app.ipa")
        let idle = try connect(package, sends: false)
        defer { close(idle) }

        var last = URLRequest(url: package)
        last.setValue("bytes=600000-", forHTTPHeaderField: "Range")
        let (end, _) = try await URLSession.shared.data(for: last)
        XCTAssertEqual(end, content[600_000...])
        XCTAssertFalse(progress.lines.contains("1.0"), "The last byte alone doesn't mean that iOS has everything")
        await withTaskGroup(of: Void.self) { group in
            for start in stride(from: 0, to: 600_000, by: 200_000) {
                group.addTask {
                    var part = URLRequest(url: package)
                    part.setValue("bytes=\(start)-\(start + 199_999)", forHTTPHeaderField: "Range")
                    let data = try? await URLSession.shared.data(for: part).0
                    XCTAssertEqual(data, content[start..<(start + 200_000)])
                }
            }
        }
        await fulfillment(of: [finished], timeout: 10)
    }

    func testAStoppedServerIsGone() async throws {
        let install = try AppInstall(ipa: write(Data([1]), "app.ipa"), app: metadata) { _ in }
        let address = install.safariURL
        close(try connect(address))
        install.stop()
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertThrowsError(try connect(address))
    }

    private func connect(_ url: URL, sends: Bool = true) throws -> Int32 {
        #if canImport(Darwin)
        let client = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let client = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = UInt16(try XCTUnwrap(url.port)).bigEndian
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Darwin)
                Darwin.connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                #else
                Glibc.connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                #endif
            }
        }
        guard status == 0 else { close(client); throw URLError(.cannotConnectToHost) }
        if sends {
            let request = "GET \(url.path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
            XCTAssertEqual(send(client, request, request.utf8.count, 0), request.utf8.count)
        }
        return client
    }

    func testRanges() {
        XCTAssertEqual(InstallServer.range(" bytes=0-", size: 10), 0..<10)
        XCTAssertEqual(InstallServer.range("bytes=2-4", size: 10), 2..<5)
        XCTAssertEqual(InstallServer.range("bytes=8-99", size: 10), 8..<10)
        XCTAssertEqual(InstallServer.range("bytes=-3", size: 10), 7..<10)
        for bad in ["bytes=10-", "bytes=4-2", "bytes=-0", "bytes=-", "bytes=0-1,3-4", "items=0-1", "bytes=a-b", "bytes=--1"] {
            XCTAssertNil(InstallServer.range(bad, size: 10), bad)
        }
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    var lines: [String] { lock.withLock { all } }
    func add(_ line: String) { lock.withLock { all.append(line) } }
}
