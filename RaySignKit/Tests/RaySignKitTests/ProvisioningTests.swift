import XCTest
@_spi(Testing) @testable import RaySignKit

final class ProvisioningTests: TemporaryFolderTestCase {
    func testReadingAProfile() throws {
        let profile = try Fixture.profile("explicit")
        XCTAssertEqual(profile.name, "Test explicit")
        XCTAssertEqual(profile.teamIdentifier, Fixture.team)
        XCTAssertEqual(profile.applicationIdentifierPrefix, Fixture.team)
        XCTAssertEqual(profile.bundleIdentifierPattern, "app.raysign.sample")
        XCTAssertEqual(profile.platforms, ["iOS"])
        XCTAssertEqual(profile.distribution, .development)
        XCTAssertEqual(profile.deviceCount, 1)
        XCTAssertFalse(profile.isExpired())
        XCTAssertFalse(profile.isAppleSigned)
        XCTAssertTrue(profile.contains(certificateFingerprint: try Fixture.identity().summary.fingerprint))
        XCTAssertTrue(profile.entitlementDescriptions.contains { $0.key == "get-task-allow" && $0.value == "Yes" })
        XCTAssertEqual(try Fixture.profile("appstore").distribution, .appStore)
        XCTAssertTrue(try Fixture.profile("expired-profile").isExpired())
    }

    func testIdentifierMatching() throws {
        let wildcard = try Fixture.profile("wildcard"), explicit = try Fixture.profile("explicit")
        XCTAssertTrue(wildcard.isWildcard)
        XCTAssertTrue(wildcard.covers(bundleIdentifier: "anything.at.all"))
        XCTAssertTrue(explicit.covers(bundleIdentifier: "app.raysign.sample"))
        for other in ["app.raysign.sample.widget", "app.raysign.Sample", "app.raysign", ""] {
            XCTAssertFalse(explicit.covers(bundleIdentifier: other), other)
        }
    }

    func testTamperedAndForeignFilesAreRejected() throws {
        var tampered = try Fixture.data("explicit.mobileprovision")
        let range = try XCTUnwrap(tampered.range(of: Data("app.raysign.sample".utf8)))
        tampered.replaceSubrange(range, with: Data("app.raysign.simple".utf8))
        assertThrows(ProfileError.invalidSignature) { try ProvisioningProfile(data: tampered) }
        assertThrows(ProfileError.notAProfile) { try ProvisioningProfile(data: Data(count: 4096)) }
        assertThrows(ProfileError.notAProfile) { try ProvisioningProfile(data: Data()) }
        assertThrows(ProfileError.notAProfile) { try ProvisioningProfile(data: Fixture.data("valid.p12")) }
    }

    func testChoosingAProfileForAnExtension() throws {
        let explicit = try Fixture.profile("explicit"), widget = try Fixture.profile("extension"), wildcard = try Fixture.profile("wildcard")
        let others = [wildcard, widget, try Fixture.profile("foreign"), try Fixture.profile("expired-profile")]
        let fingerprint = try Fixture.identity().summary.fingerprint
        func pick(_ identifier: String, _ others: [ProvisioningProfile]) -> String? {
            ProfileSelector.profile(for: identifier, selected: explicit, others: others, certificateFingerprint: fingerprint)?.id
        }
        XCTAssertEqual(pick("app.raysign.sample", others), explicit.id)
        XCTAssertEqual(pick("app.raysign.sample.widget", others), widget.id)
        XCTAssertEqual(pick("app.raysign.sample.share", others), wildcard.id)
        XCTAssertNil(pick("app.raysign.sample.share", Array(others.dropFirst())))
    }

    // MARK: Entitlements

    private func resolve(_ original: PropertyList?, _ profile: ProvisioningProfile, _ mode: EntitlementsMode) throws -> (PropertyList, [String]) {
        let result = try EntitlementsResolver.resolve(original: original, profile: profile, bundleIdentifier: "app.raysign.sample", mode: mode)
        return (try PropertyListFile.decode(result.xml).0, result.removed)
    }

    func testEntitlementsAreLimitedToTheProfile() throws {
        let profile = try Fixture.profile("explicit")
        let (values, removed) = try resolve([
            "application-identifier": "ORIGINAL01.app.raysign.sample",
            "aps-environment": "production",
            "com.apple.security.application-groups": ["group.app.raysign.sample", "group.someone.else"],
            "keychain-access-groups": ["ORIGINAL01.shared"]
        ], profile, .matchApp)
        XCTAssertEqual(values["application-identifier"] as? String, "RAYTEST001.app.raysign.sample")
        XCTAssertEqual(values["com.apple.security.application-groups"] as? [String], ["group.app.raysign.sample"])
        XCTAssertEqual(values["keychain-access-groups"] as? [String], ["RAYTEST001.app.raysign.sample", "RAYTEST001.shared"])
        XCTAssertNil(values["aps-environment"])
        XCTAssertEqual(removed, ["aps-environment"])
        XCTAssertTrue(EntitlementsResolver.isAllowed(values, by: profile))
    }

    func testFullProfileEntitlementsHaveNoWildcards() throws {
        let profile = try Fixture.profile("explicit")
        let (values, _) = try resolve(nil, profile, .fullProfile)
        XCTAssertEqual(values["com.apple.security.application-groups"] as? [String], ["group.app.raysign.sample"])
        XCTAssertFalse("\(values)".contains("*"))
        XCTAssertTrue(EntitlementsResolver.isAllowed(values, by: profile))
        XCTAssertFalse(EntitlementsResolver.isAllowed(values.merging(["aps-environment": "production"]) { $1 }, by: profile))
        XCTAssertFalse(EntitlementsResolver.isAllowed(["application-identifier": "OTHERTEAM1.app"], by: profile))
    }

    // MARK: Storage

    @MainActor
    func testProfilesPersist() throws {
        let layout = try StorageLayout(root: folder)
        let manager = ProfileManager(layout: layout)
        let profile = try manager.add(Fixture.data("explicit.mobileprovision"))
        try manager.add(Fixture.data("explicit.mobileprovision"))
        try manager.add(Fixture.data("expired-profile.mobileprovision"))
        XCTAssertEqual(manager.profiles.map(\.name), ["Test explicit", "Test expired-profile"], "Expired profiles come last")
        XCTAssertEqual(ProfileManager(layout: layout).profiles, manager.profiles)

        try Data("broken".utf8).write(to: layout.profileFolder.appendingPathComponent("x.mobileprovision"))
        let reloaded = ProfileManager(layout: layout)
        XCTAssertEqual(reloaded.profiles.count, 2)
        XCTAssertNotNil(reloaded.loadProblem)
        try reloaded.remove(profile.id)
        XCTAssertEqual(reloaded.profiles.count, 1)
    }

    // MARK: Compatibility

    private func errors(
        certificate: String = "valid", profile: String = "wildcard", others: [String] = [], edit: (inout SigningOptions) -> Void = { _ in }
    ) throws -> Set<CompatibilityIssue.Code> {
        var options = SigningOptions()
        edit(&options)
        let issues = CompatibilityChecker.check(
            app: try IPAInspector.inspect(Fixture.url("sample.ipa")), certificate: try Fixture.identity(certificate).summary,
            profile: try Fixture.profile(profile), additionalProfiles: try others.map(Fixture.profile), options: options,
            at: Date(), requiresAppleTrust: false
        )
        return Set(issues.filter { $0.severity == .error }.map(\.code))
    }

    func testCompatibility() throws {
        XCTAssertEqual(try errors(), [])
        XCTAssertEqual(try errors(certificate: "expired"), [.certificateExpired, .certificateNotInProfile])
        XCTAssertEqual(try errors(certificate: "nosign"), [.certificateUnusable, .certificateNotInProfile])
        XCTAssertEqual(try errors(profile: "foreign"), [.certificateNotInProfile, .teamMismatch])
        XCTAssertEqual(try errors(profile: "expired-profile"), [.profileExpired])
        XCTAssertEqual(try errors(profile: "tvos"), [.profilePlatform])
        XCTAssertEqual(try errors(profile: "explicit"), [.nestedNotCovered])
        XCTAssertEqual(try errors(profile: "explicit", others: ["extension"]), [])
        XCTAssertEqual(try errors(profile: "explicit") { $0.removesExtensions = true }, [])
        XCTAssertEqual(try errors(profile: "explicit") { $0.bundleIdentifier = "com.example.app"; $0.removesExtensions = true }, [.identifierNotCovered])
        XCTAssertEqual(try errors { $0.bundleIdentifier = "bad identifier"; $0.version = "one" }, [.invalidOption])
    }

    func testOnlyAppleCertificatesAreAcceptedByDefault() throws {
        let issues = CompatibilityChecker.check(
            app: try IPAInspector.inspect(Fixture.url("sample.ipa")), certificate: try Fixture.identity().summary,
            profile: try Fixture.profile(), options: SigningOptions()
        )
        XCTAssertEqual(Set(issues.filter { $0.severity == .error }.map(\.code)), [.certificateUnusable, .profileUntrusted])
    }
}
