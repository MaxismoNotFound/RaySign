#if RAYSIGN_UITEST
import Foundation
import RaySignKit

/// Fills a fresh storage folder with the generated test files. Compiled only into the Debug-UITest build.
@MainActor
enum UITestSeed {
    static func model() throws -> AppModel {
        let environment = ProcessInfo.processInfo.environment
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("UITest-\(UUID().uuidString)")
        let layout = try StorageLayout(root: root)
        guard environment["RAYSIGN_SEED"] == "1", let path = environment["RAYSIGN_FIXTURES"] else {
            return AppModel(layout: layout, loader: FixtureLoader(folder: nil))
        }
        let folder = URL(fileURLWithPath: path)
        func data(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }

        let certificates = CertificateManager(layout: layout, secrets: KeychainSecretStore())
        try certificates.add(p12: data("valid.p12"), password: "correct-horse")
        // The test authority isn't Apple. Marking it as such here lets the screens show their usual state.
        let file = root.appendingPathComponent("certificates.json")
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"isAppleIssued\":false", with: "\"isAppleIssued\":true")
        try text.write(to: file, atomically: true, encoding: .utf8)

        let model = AppModel(layout: layout, loader: FixtureLoader(folder: folder))
        for name in ["wildcard", "explicit", "extension"] { try model.profiles.add(data("\(name).mobileprovision")) }
        Task {
            _ = try await model.sources.add("https://fixture.test/source.json")
            model.signing.select(try await model.library.add(folder.appendingPathComponent("sample.ipa")))
        }
        return model
    }
}

private struct FixtureLoader: SourceLoading {
    let folder: URL?

    func load(_ url: URL, etag: String?) async throws -> SourceResponse {
        guard let folder else { throw SourceError.offline }
        return .content(try Data(contentsOf: folder.appendingPathComponent("source.json")), etag: nil)
    }
}
#endif
