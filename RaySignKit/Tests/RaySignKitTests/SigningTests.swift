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

    /// The sample app in a file with other contents.
    static func resigned(in folder: URL) async throws -> URL {
        var request = SigningRequest(
            ipa: try Fixture.url("sample.ipa"), identity: try Fixture.identity(), profile: try Fixture.profile(),
            options: SigningOptions(), output: folder.appendingPathComponent("resigned.ipa")
        )
        request.requiresAppleTrust = false
        return try await SigningEngine(workspace: folder.appendingPathComponent("resigning")).sign(request) { _ in }.output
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

    /// With a profile for one identifier, extensions share it instead of stopping the whole app.
    func testExtensionsWithoutAProfileShareTheOneOfTheApp() async throws {
        let app = try extract(try await sign(try request(profile: "explicit")).output)
        let widget = app.appendingPathComponent("PlugIns/Widget.appex")
        XCTAssertEqual(try PropertyListFile.read(widget.appendingPathComponent("Info.plist"))["CFBundleIdentifier"] as? String, "app.raysign.sample.widget")
        XCTAssertEqual(try Data(contentsOf: widget.appendingPathComponent("embedded.mobileprovision")), try Fixture.data("explicit.mobileprovision"))
        let entitlements = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: widget.appendingPathComponent("Widget")))
        XCTAssertEqual(entitlements["application-identifier"] as? String, "RAYTEST001.app.raysign.sample", "The profile grants no other")
    }

    func testLibrariesAreAddedAndLoaded() async throws {
        let library = try write(try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib"), "Tweak.dylib")
        var request = try request()
        request.dylibs = [library]
        let result = try await sign(request)
        XCTAssertEqual(result.verification.binaries, 5, "The library is signed and verified with the rest")
        let app = try extract(result.output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Frameworks/Tweak.dylib").path))
        let slices = try MachOFile(Data(contentsOf: app.appendingPathComponent("Sample"))).slices
        XCTAssertEqual(slices.count, 2)
        for slice in slices {
            XCTAssertEqual(slice.libraries.filter { $0.contains("Tweak") }, ["@executable_path/Frameworks/Tweak.dylib"])
            XCTAssertTrue(slice.libraries.contains("@rpath/Kit.framework/Kit"), "The app's own libraries stay")
        }
    }

    /// The path grows from 27 to 52 characters here, and shrinks in the framework case.
    func testTweaksGetElleKitForSubstrate() async throws {
        let substrate = folder.appendingPathComponent("CydiaSubstrate.framework")
        try FileManager.default.createDirectory(at: substrate, withIntermediateDirectories: true)
        let library = try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib")
        try library.write(to: substrate.appendingPathComponent("CydiaSubstrate"))
        try PropertyListFile.xml([
            "CFBundleIdentifier": "ellekit", "CFBundleExecutable": "CydiaSubstrate", "CFBundlePackageType": "FMWK"
        ]).write(to: substrate.appendingPathComponent("Info.plist"))

        var request = try request()
        request.substrate = substrate
        for (name, needed) in [
            ("Plain", "@rpath/Other.dylib"), ("Old", "/usr/lib/libsubstrate.dylib"),
            ("New", "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate")
        ] {
            let tweak = try write(library, "\(name).dylib")
            try MachOFile.addLibrary(needed, to: tweak)
            try MachOFile.addLibrary("/usr/lib/last.dylib", to: tweak)
            request.dylibs.append(tweak)
        }
        let result = try await sign(request)
        XCTAssertEqual(result.verification.binaries, 8)
        XCTAssertEqual(result.verification.bundles, 4)
        let frameworks = try extract(result.output).appendingPathComponent("Frameworks")
        for (name, needed) in [
            ("Plain", "@rpath/Other.dylib"), ("Old", "@loader_path/CydiaSubstrate.framework/CydiaSubstrate"),
            ("New", "@loader_path/CydiaSubstrate.framework/CydiaSubstrate")
        ] {
            let slice = try XCTUnwrap(MachOFile(Data(contentsOf: frameworks.appendingPathComponent("\(name).dylib"))).slices.first)
            XCTAssertEqual(Array(slice.libraries.suffix(2)), [needed, "/usr/lib/last.dylib"], "The order stays")
        }

        request.dylibs.removeLast(2)
        request.output = folder.appendingPathComponent("plain.ipa")
        let plain = try extract(try await sign(request).output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.appendingPathComponent("Frameworks/CydiaSubstrate.framework").path), "Only where it's needed")
    }

    func testALibraryNeedsRoomInTheHeader() throws {
        let url = try write(try Fixture.entry("Payload/Sample.app/Sample"), "Sample")
        let before = try Data(contentsOf: url)
        assertThrows(MachOError.unsupported("no room for another library")) {
            try MachOFile.addLibrary("@executable_path/" + String(repeating: "x", count: 0x4000), to: url)
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    @MainActor
    func testDylibsAreCheckedAndKept() throws {
        let layout = try StorageLayout(root: folder.appendingPathComponent("store"))
        let manager = DylibManager(layout: layout)
        let library = try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib")
        XCTAssertEqual(try manager.add(write(library, "Tweak.dylib")), "Tweak.dylib")
        try manager.add(write(library, "Tweak.dylib"))
        XCTAssertEqual(manager.names, ["Tweak.dylib"], "The same name replaces the file")
        XCTAssertEqual(DylibManager(layout: layout).names, ["Tweak.dylib"])
        assertThrows(MachOError.notALibrary) { try manager.add(self.write(try Fixture.entry("Payload/Sample.app/Sample"), "App.dylib")) }
        assertThrows(MachOError.notALibrary) { try manager.add(self.write(Data(count: 4096), "Zeros.dylib")) }
        XCTAssertEqual(manager.names, ["Tweak.dylib"])
        try manager.remove("Tweak.dylib")
        XCTAssertEqual(DylibManager(layout: layout).names, [])
    }

    func testInjectionFollowsTheChosenPathFolderAndExtensions() async throws {
        let library = try write(try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib"), "Tweak.dylib")
        let cases: [(SigningOptions.InjectionPath, SigningOptions.InjectionFolder, file: String, app: String, widget: String, appFolder: String?, widgetFolder: String?)] = [
            (.executable, .root, "Tweak.dylib", "@executable_path/Tweak.dylib", "@executable_path/../../Tweak.dylib", nil, nil),
            (.executable, .frameworks, "Frameworks/Tweak.dylib", "@executable_path/Frameworks/Tweak.dylib", "@executable_path/../../Frameworks/Tweak.dylib", nil, nil),
            (.rpath, .root, "Tweak.dylib", "@rpath/Tweak.dylib", "@rpath/Tweak.dylib", "@executable_path", "@executable_path/../.."),
            (.rpath, .frameworks, "Frameworks/Tweak.dylib", "@rpath/Tweak.dylib", "@rpath/Tweak.dylib", "@executable_path/Frameworks", "@executable_path/../../Frameworks")
        ]
        for (index, (path, place, file, inApp, inWidget, appFolder, widgetFolder)) in cases.enumerated() {
            var request = try request {
                $0.injectionPath = path
                $0.injectionFolder = place
                $0.injectsIntoExtensions = true
            }
            request.dylibs = [library]
            request.output = folder.appendingPathComponent("\(index).ipa")
            let app = try extract(try await sign(request).output)
            XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent(file).path), file)
            for (binary, wanted, searched) in [("Sample", inApp, appFolder), ("PlugIns/Widget.appex/Widget", inWidget, widgetFolder)] {
                for slice in try MachOFile(Data(contentsOf: app.appendingPathComponent(binary))).slices {
                    XCTAssertEqual(slice.libraries.filter { $0.contains("Tweak") }, [wanted], binary)
                    if let searched { XCTAssertEqual(slice.searchPaths.filter { $0 == searched }.count, 1, "\(binary) must look there, and only once") }
                }
            }
        }
    }

    func testExtensionsAreLeftAloneUnlessAsked() async throws {
        var request = try request()
        request.dylibs = [try write(try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib"), "Tweak.dylib")]
        let app = try extract(try await sign(request).output)
        let widget = try MachOFile(Data(contentsOf: app.appendingPathComponent("PlugIns/Widget.appex/Widget")))
        XCTAssertFalse(widget.slices.contains { $0.libraries.contains { $0.contains("Tweak") } })
    }

    func testAppFeaturesAreSwitchedOn() async throws {
        let info = try PropertyListFile.read(extract(try await sign(try request {
            $0.enablesITunesSharing = true
            $0.enablesProMotion = true
            $0.enablesGameMode = true
            $0.requiresFullScreen = true
        }).output).appendingPathComponent("Info.plist"))
        for key in ["UIFileSharingEnabled", "CADisableMinimumFrameDurationOnPhone", "LSSupportsGameMode", "GCSupportsGameMode", "UIRequiresFullScreen"] {
            XCTAssertEqual(info[key] as? Bool, true, key)
        }
        XCTAssertNil(info["LSSupportsOpeningDocumentsInPlace"], "Only the other sharing option shows the app in Files")
    }

    func testURLSchemesAndCompatibilityModeAreRemoved() throws {
        let app = folder.appendingPathComponent("Plain.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let info = app.appendingPathComponent("Info.plist")
        for isOn in [false, true] {
            try PropertyListFile.xml([
                "CFBundleIdentifier": "a.b", "CFBundleURLTypes": [["CFBundleURLSchemes": ["plain"]]], "UIDesignRequiresCompatibility": true
            ]).write(to: info)
            var options = SigningOptions()
            options.removesURLSchemes = isOn
            options.enablesLiquidGlass = isOn
            try AppBundleEditor.apply(options, to: app)
            let result = try PropertyListFile.read(info)
            XCTAssertEqual(result["CFBundleURLTypes"] == nil, isOn)
            XCTAssertEqual(result["UIDesignRequiresCompatibility"] == nil, isOn)
        }
    }

    func testLocalizedNamesStayWhenAsked() async throws {
        let app = try extract(try await sign(try request { $0.displayName = "Renamed"; $0.renamesLocalizations = false }).output)
        XCTAssertEqual(try PropertyListFile.read(app.appendingPathComponent("Info.plist"))["CFBundleDisplayName"] as? String, "Renamed")
        let name = try PropertyListFile.read(app.appendingPathComponent("en.lproj/InfoPlist.strings"))["CFBundleDisplayName"] as? String
        XCTAssertNotNil(name)
        XCTAssertNotEqual(name, "Renamed")
    }

    func testTheProfileCanBeLeftOut() async throws {
        let output = try await sign(try request(profile: "explicit", others: ["extension"]) { $0.removesProfile = true }).output
        let app = try extract(output)
        for path in ["", "PlugIns/Widget.appex/"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent(path + "embedded.mobileprovision").path), path)
        }
        let main = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: app.appendingPathComponent("Sample")))
        XCTAssertEqual(main["application-identifier"] as? String, "RAYTEST001.app.raysign.sample", "The signature still claims what the profile grants")
        let verifier = SignatureVerifier(certificate: try Fixture.identity().certificate, teamIdentifier: Fixture.team)
        XCTAssertThrowsError(try verifier.verify(app: app, profiles: [try Fixture.profile("explicit"), try Fixture.profile("extension")]), "Unexpected without the option")
    }

    func testSubstrateStaysWhenAsked() async throws {
        let tweak = try write(try Fixture.entry("Payload/Sample.app/Frameworks/libloose.dylib"), "Tweak.dylib")
        try MachOFile.addLibrary("/usr/lib/libsubstrate.dylib", to: tweak)
        var request = try request { $0.replacesSubstrate = false }
        request.dylibs = [tweak]
        request.substrate = folder.appendingPathComponent("CydiaSubstrate.framework")
        let app = try extract(try await sign(request).output)
        let added = try MachOFile(Data(contentsOf: app.appendingPathComponent("Frameworks/Tweak.dylib")))
        XCTAssertEqual(added.slices.first?.libraries.last, "/usr/lib/libsubstrate.dylib")
    }

    func testModifyingOnlySignsNothing() async throws {
        var request = try request(profile: "prefix") { $0.signs = false; $0.displayName = "Renamed" }
        // Nothing here needs the certificate, so an expired one is no obstacle.
        request.identity = try Fixture.identity("expired")
        let result = try await sign(request)
        XCTAssertEqual(result.metadata.name, "Renamed")
        XCTAssertEqual(result.metadata.bundleIdentifier, "app.raysign.sample", "The profile has no say")
        XCTAssertEqual(result.verification, VerificationReport())
        let app = try extract(result.output)
        for path in ["_CodeSignature", "embedded.mobileprovision"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent(path).path), path)
        }
    }

    /// iOS decides by the SDK version whether an app gets the design of iOS 26.
    func testLiquidGlassRaisesOnlyOlderSDKVersions() throws {
        func binary(_ command: [UInt32]) throws -> URL {
            let linkEdit = Data("__LINKEDIT".utf8) + Data(count: 6)
            var data = Data()
            for value in [0xFEED_FACF, 0x0100_000C, 0, 2, 2, UInt32(72 + command.count * 4), 0, 0] as [UInt32] { data.append(le: value) }
            data.append(le: 0x19 as UInt32); data.append(le: 72 as UInt32); data.append(linkEdit)
            for value in [0, 0, 0x4000, 0] as [UInt64] { data.append(le: value) }
            for _ in 0..<4 { data.append(le: 0 as UInt32) }
            for value in command { data.append(le: value) }
            data.append(Data(count: 0x4000))
            return try write(data, "binary")
        }
        let old: UInt32 = 17 << 16, new: UInt32 = 26 << 16, newer: UInt32 = 27 << 16 | 3 << 8
        for (before, after) in [
            ([0x32, 24, 2, 15 << 16, old, 0], [0x32, 24, 2, 15 << 16, new, 0]),
            ([0x32, 24, 2, 15 << 16, newer, 0], [0x32, 24, 2, 15 << 16, newer, 0]),
            ([0x25, 16, 12 << 16, old], [0x25, 16, 12 << 16, new])
        ] as [([UInt32], [UInt32])] {
            let url = try binary(before)
            try MachOFile.raiseSDK(of: url, to: 26)
            XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: binary(after)))
        }
    }

    /// Every saved library contains options, so none may become unreadable when an option is added.
    func testOptionsSurviveSavingAndOlderVersions() throws {
        var options = SigningOptions()
        options.bundleIdentifier = "a.b"; options.displayName = "A"; options.version = "1"; options.minimumOSVersion = "16.0"
        options.removesExtensions = true; options.removesWatchApp = true; options.removesDeviceRestrictions = true; options.enablesFileSharing = true
        options.entitlements = .fullProfile; options.compression = .smallest; options.ppqSuffix = "x"; options.dylibs = ["T.dylib"]
        options.signs = false; options.injectionPath = .rpath; options.injectionFolder = .root; options.injectsIntoExtensions = true
        options.enablesITunesSharing = true; options.enablesProMotion = true; options.enablesGameMode = true; options.requiresFullScreen = true
        options.removesURLSchemes = true; options.removesProfile = true; options.renamesLocalizations = false
        options.replacesSubstrate = false; options.enablesLiquidGlass = true
        for (field, other) in zip(Mirror(reflecting: options).children, Mirror(reflecting: SigningOptions()).children) {
            XCTAssertNotEqual("\(field.value)", "\(other.value)", "\(field.label ?? "") isn't covered by this test")
        }
        XCTAssertEqual(try JSONDecoder().decode(SigningOptions.self, from: JSONEncoder().encode(options)), options)
        XCTAssertEqual(try JSONDecoder().decode(SigningOptions.self, from: Data("{}".utf8)), SigningOptions())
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

    func testTheIdentifierIsFittedToTheProfile() async throws {
        let result = try await sign(try request(profile: "prefix"))
        XCTAssertEqual(result.metadata.bundleIdentifier, "com.example.app.raysign.sample")
        let app = try extract(result.output)
        let widget = try PropertyListFile.read(app.appendingPathComponent("PlugIns/Widget.appex/Info.plist"))
        XCTAssertEqual(widget["CFBundleIdentifier"] as? String, "com.example.app.raysign.sample.widget")
        let main = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: app.appendingPathComponent("Sample")))
        XCTAssertEqual(main["application-identifier"] as? String, "RAYTEST001.com.example.app.raysign.sample")
    }

    /// Hevy closed at once under another identifier, because its photo editor's license is made for its own.
    func testAppsKeepTheirIdentifierUnderAProfileForAnotherOne() async throws {
        var request = try request(profile: "extension", others: ["wildcard"])
        for typed in [nil, "com.example.mine"] {
            request.options.bundleIdentifier = typed
            request.output = folder.appendingPathComponent("\(typed ?? "own").ipa")
            let result = try await sign(request)
            XCTAssertEqual(result.metadata.bundleIdentifier, typed ?? "app.raysign.sample")
            let app = try extract(result.output)
            XCTAssertEqual(try Data(contentsOf: app.appendingPathComponent("embedded.mobileprovision")), try Fixture.data("extension.mobileprovision"), "The chosen profile wins")
            let main = try XCTUnwrap(CodeSignature.entitlements(ofBinaryAt: app.appendingPathComponent("Sample")))
            XCTAssertEqual(main["application-identifier"] as? String, "RAYTEST001.app.raysign.sample.widget", "The profile grants no other")
        }
    }

    func testPPQProtectionReachesTheExtensionsToo() async throws {
        let result = try await sign(try request(profile: "ppq") { $0.ppqSuffix = "a1b2c3" })
        XCTAssertEqual(result.metadata.bundleIdentifier, "app.raysign.sample.a1b2c3")
        let widget = try PropertyListFile.read(extract(result.output).appendingPathComponent("PlugIns/Widget.appex/Info.plist"))
        XCTAssertEqual(widget["CFBundleIdentifier"] as? String, "app.raysign.sample.a1b2c3.widget")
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
