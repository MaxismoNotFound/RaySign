import XCTest
@_spi(Testing) @testable import RaySignKit

final class SigningTests: TemporaryFolderTestCase {
    private func request(profile: String = "wildcard", others: [String] = [], edit: (inout SigningOptions) -> Void = { _ in }) throws -> SigningRequest {
        var options = SigningOptions()
        edit(&options)
        var request = SigningRequest(
            ipa: try Fixture.url("sample.ipa"), identity: try Fixture.identity(), profile: try Fixture.profile(profile),
            additionalProfiles: try others.map(Fixture.profile), options: options, output: folder.appendingPathComponent("out/signed.ipa")
        )
        request.requiresAppleTrust = false
        return request
    }

    private func sign(_ request: SigningRequest, progress: @escaping @Sendable (SigningProgress) -> Void = { _ in }) async throws -> SigningResult {
        try await SigningEngine(workspace: folder.appendingPathComponent("work")).sign(request, progress: progress)
    }

    private func extract(_ ipa: URL) throws -> URL {
        let target = folder.appendingPathComponent("extracted-\(UUID())")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let reader = try ZipReader(url: ipa)
        _ = try IPAExtractor.extract(reader, to: target) { _ in }
        return target.appendingPathComponent(try IPAInspector.inspect(reader, url: ipa).appFolder)
    }

    func testSigningKeepsTheOriginalAndReportsRealProgress() async throws {
        let request = try request()
        let before = try FileHashing.digests(of: request.ipa).sha256
        let log = ProgressLog()
        let result = try await sign(request) { log.append($0) }

        XCTAssertEqual(try FileHashing.digests(of: request.ipa).sha256, before)
        XCTAssertEqual(result.metadata.bundleIdentifier, "app.raysign.sample")
        XCTAssertEqual(result.verification.bundles, 3)
        XCTAssertEqual(result.verification.binaries, 4)
        XCTAssertGreaterThan(result.verification.sealedFiles, 8)
        XCTAssertEqual(result.removedEntitlements["app.raysign.sample"], ["aps-environment", "com.apple.security.application-groups"])

        let steps = log.values
        XCTAssertEqual(steps.map(\.fraction), steps.map(\.fraction).sorted(), "Progress must not go backwards")
        XCTAssertEqual(steps.last?.fraction, 1)
        XCTAssertEqual(Set(steps.map(\.phase)), Set(SigningProgress.Phase.allCases))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("work").path), [], "Temporary files must be removed")
    }

    /// Apple's own tool is the independent judge of the signature format.
    func testAppleCodesignAcceptsTheResult() async throws {
        #if os(macOS)
        let app = try extract(try await sign(try request()).output)
        for path in ["", "Frameworks/Kit.framework", "Frameworks/libloose.dylib", "PlugIns/Widget.appex"] {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            process.arguments = ["--verify", "--strict", "--deep", "--all-architectures", "-vvv", app.appendingPathComponent(path).path]
            process.standardError = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            // The designated requirement asks for Apple's authority, which a test certificate can't satisfy.
            XCTAssertTrue(output.contains("valid on disk"), "\(path): \(output)")
        }
        #endif
    }

    func testEveryExecutableGetsItsOwnProfileAndEntitlements() async throws {
        let app = try extract(try await sign(try request(profile: "explicit", others: ["extension"])).output)
        let extensionFolder = app.appendingPathComponent("PlugIns/Widget.appex")
        XCTAssertEqual(try Data(contentsOf: app.appendingPathComponent("embedded.mobileprovision")), try Fixture.data("explicit.mobileprovision"))
        XCTAssertEqual(try Data(contentsOf: extensionFolder.appendingPathComponent("embedded.mobileprovision")), try Fixture.data("extension.mobileprovision"))

        let main = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: app.appendingPathComponent("Sample")))
        XCTAssertEqual(main["com.apple.security.application-groups"] as? [String], ["group.app.raysign.sample"])
        let widget = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: extensionFolder.appendingPathComponent("Widget")))
        XCTAssertEqual(widget["application-identifier"] as? String, "RAYTEST001.app.raysign.sample.widget")
        // Zsign gives libraries an empty list, which iOS treats like none.
        XCTAssertEqual(try CodeSignature.entitlements(ofBinaryAt: app.appendingPathComponent("Frameworks/Kit.framework/Kit"))?.count ?? 0, 0)
    }

    func testOptionsAreApplied() async throws {
        let result = try await sign(try request {
            $0.bundleIdentifier = "com.example.renamed"
            $0.displayName = "Renamed"
            $0.version = "9.1"
            $0.minimumOSVersion = "16.0"
            $0.removesDeviceRestrictions = true
            $0.enablesFileSharing = true
            $0.compression = .none
        })
        XCTAssertEqual(result.metadata, AppMetadata(
            bundleIdentifier: "com.example.renamed", name: "Renamed", version: "9.1", build: "27", minimumOSVersion: "16.0", executable: "Sample"
        ))
        let app = try extract(result.output)
        let info = try PropertyListFile.read(app.appendingPathComponent("Info.plist"))
        XCTAssertNil(info["UISupportedDevices"])
        XCTAssertEqual(info["UIFileSharingEnabled"] as? Bool, true)
        XCTAssertEqual(try PropertyListFile.read(app.appendingPathComponent("en.lproj/InfoPlist.strings"))["CFBundleDisplayName"] as? String, "Renamed")
        let widget = try PropertyListFile.read(app.appendingPathComponent("PlugIns/Widget.appex/Info.plist"))
        XCTAssertEqual(widget["CFBundleIdentifier"] as? String, "com.example.renamed.widget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Empty").path), "Empty folders are kept")
    }

    func testRemovingExtensions() async throws {
        let result = try await sign(try request(profile: "explicit") { $0.removesExtensions = true })
        XCTAssertEqual(try IPAInspector.inspect(result.output).nested.map(\.kind), [.framework])
    }

    func testASignedAppCanBeSignedAgain() async throws {
        let first = try await sign(try request())
        var second = try request()
        second.ipa = first.output
        second.output = folder.appendingPathComponent("again.ipa")
        let result = try await sign(second)
        XCTAssertEqual(result.verification, first.verification)
    }

    func testIncompatibleRequestsProduceNothing() async throws {
        for (profile, certificate) in [("foreign", "valid"), ("expired-profile", "valid"), ("wildcard", "expired")] {
            var request = try request(profile: profile)
            request.identity = try Fixture.identity(certificate)
            do {
                _ = try await sign(request)
                XCTFail("\(profile) with \(certificate) must fail")
            } catch SigningError.incompatible(let reasons) {
                XCTAssertFalse(reasons.isEmpty)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: request.output.path))
        }
        var untrusted = try request()
        untrusted.requiresAppleTrust = true
        do { _ = try await sign(untrusted); XCTFail("A test certificate must be refused in the app") } catch SigningError.incompatible {}
    }

    func testExistingFilesAreNeverOverwritten() async throws {
        let request = try request()
        _ = try await sign(request)
        let digest = try FileHashing.digests(of: request.output).sha256
        do { _ = try await sign(request); XCTFail("Must not overwrite") } catch {}
        XCTAssertEqual(try FileHashing.digests(of: request.output).sha256, digest)
    }

    func testCancelling() async throws {
        let request = try request()
        let task = Task { try await self.sign(request) { if $0.phase == .signing { withUnsafeCurrentTask { $0?.cancel() } } } }
        do {
            _ = try await task.value
            XCTFail("The task was cancelled")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.output.path))
    }

    // MARK: Verification

    func testVerifierNoticesEveryKindOfChange() async throws {
        let output = try await sign(try request()).output
        let verifier = SignatureVerifier(certificate: try Fixture.identity().certificate, teamIdentifier: Fixture.team)
        let profiles = [try Fixture.profile()]
        XCTAssertNoThrow(try verifier.verify(app: try extract(output), profiles: profiles))

        let changes: [(String, (URL) throws -> Void)] = [
            ("code", { try Self.flipByte(at: 0x4100, in: $0.appendingPathComponent("Sample")) }),
            ("framework code", { try Self.flipByte(at: 0x4100, in: $0.appendingPathComponent("Frameworks/Kit.framework/Kit")) }),
            ("loose library", { try Self.flipByte(at: 0x100, in: $0.appendingPathComponent("Frameworks/libloose.dylib")) }),
            ("resource", { try Self.flipByte(at: 5, in: $0.appendingPathComponent("data.txt")) }),
            ("added file", { try Data("x".utf8).write(to: $0.appendingPathComponent("extra.txt")) }),
            ("removed file", { try FileManager.default.removeItem(at: $0.appendingPathComponent("data.txt")) }),
            ("Info.plist", { try PropertyListFile.update($0.appendingPathComponent("Info.plist")) { $0["Extra"] = true; return true } }),
            ("profile", { try Fixture.data("appstore.mobileprovision").write(to: $0.appendingPathComponent("embedded.mobileprovision")) }),
            ("seal", { try FileManager.default.removeItem(at: $0.appendingPathComponent(CodeResources.path)) })
        ]
        for (name, change) in changes {
            let app = try extract(output)
            try change(app)
            XCTAssertThrowsError(try verifier.verify(app: app, profiles: profiles), name)
        }
        let stranger = SignatureVerifier(certificate: try Fixture.identity("other").certificate, teamIdentifier: Fixture.team)
        XCTAssertThrowsError(try stranger.verify(app: try extract(output), profiles: profiles))
        XCTAssertThrowsError(try verifier.verify(app: try extract(Fixture.url("sample.ipa")), profiles: profiles), "The unsigned original")
    }

    private static func flipByte(at offset: Int, in url: URL) throws {
        var data = try Data(contentsOf: url)
        data[offset] ^= 0xFF
        try data.write(to: url)
    }

    // MARK: Hostile binaries

    func testDamagedBinariesAreRejectedOrSignedButNeverCrash() throws {
        let original = try Fixture.entry("Payload/Sample.app/Sample")
        let identity = try Fixture.identity()
        var random = SeededRandom(seed: 42)
        for _ in 0..<400 {
            var data = original
            // Headers and load commands of both architectures are where damage is dangerous.
            let start = Bool.random(using: &random) ? 0 : (try ByteReader(original).intBE(16))
            for _ in 0..<Int.random(in: 1...3, using: &random) {
                data[start + Int.random(in: 0..<1600, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            guard (try? MachOFile(data)) != nil else { continue }
            let url = try write(data, "damaged")
            try? Bridge.sign(url, identity: identity, team: Fixture.team, bundleIdentifier: "a.b", entitlements: Data(), infoPlist: Data("x".utf8), codeResources: Data("y".utf8))
        }
        for count in [0, 3, 4, 31, 32, 500, original.count / 2] {
            XCTAssertThrowsError(try MachOFile(original.prefix(count)))
        }
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [SigningProgress] = []
    var values: [SigningProgress] { lock.withLock { steps } }
    func append(_ step: SigningProgress) { lock.withLock { steps.append(step) } }
}
