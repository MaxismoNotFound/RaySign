import Foundation

/// Offers one signed IPA to iOS's own installer, from this device to this device.
public final class AppInstall: Sendable {
    private let server: InstallServer
    /// Opening this address makes iOS ask the user whether to install the app.
    public let installerURL: URL

    /// `onProgress` reports the share of the IPA that was handed to iOS. RaySign can't see what iOS does with it.
    public init(ipa: URL, app: AppMetadata, icon: URL?, identity: LocalIdentity, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        // An unguessable folder keeps web pages and other apps on this device from finding the files.
        let folder = "/\(UUID().uuidString)"
        server = try InstallServer(identity: identity) { path, sent in
            if path == folder + "/app.ipa" { onProgress(sent) }
        }
        let port = try await server.start { port in
            var resources: [String: InstallServer.Resource] = [
                folder + "/manifest.plist": .init(content: .data(try Self.manifest(for: app, at: Self.base(port) + folder, hasIcon: icon != nil)), type: "text/xml"),
                folder + "/app.ipa": .init(content: .file(ipa), type: "application/octet-stream")
            ]
            if let icon { resources[folder + "/icon.png"] = .init(content: .file(icon), type: "image/png") }
            return resources
        }
        var components = URLComponents()
        components.scheme = "itms-services"
        components.host = ""
        components.queryItems = [
            URLQueryItem(name: "action", value: "download-manifest"),
            URLQueryItem(name: "url", value: Self.base(port) + folder + "/manifest.plist")
        ]
        guard let url = components.url else { throw InstallError.server("Its address isn't valid.") }
        installerURL = url
    }

    public func stop() { server.stop() }

    private static func base(_ port: UInt16) -> String { "https://\(LocalIdentity.host):\(port)" }

    /// The list iOS's installer reads: https://support.apple.com/guide/deployment/depce7cefc4d
    static func manifest(for app: AppMetadata, at base: String, hasIcon: Bool) throws -> Data {
        var assets = [["kind": "software-package", "url": base + "/app.ipa"]]
        if hasIcon { assets.append(["kind": "display-image", "url": base + "/icon.png"]) }
        let metadata = [
            "bundle-identifier": app.bundleIdentifier, "bundle-version": app.version ?? app.build ?? "1",
            "kind": "software", "title": app.name
        ]
        return try PropertyListSerialization.data(fromPropertyList: ["items": [["assets": assets, "metadata": metadata]]], format: .xml, options: 0)
    }
}

/// Offers the profile that makes iOS trust `LocalIdentity`. It has to be plain HTTP, because nothing is
/// trusted yet; iOS shows the profile and the user decides.
public final class TrustProfileOffer: Sendable {
    private let server: InstallServer
    public let url: URL

    public init(_ identity: LocalIdentity) async throws {
        let profile = try identity.trustProfile()
        let path = "/\(UUID().uuidString)/RaySign.mobileconfig"
        server = try InstallServer(identity: nil)
        let port = try await server.start { _ in [path: .init(content: .data(profile), type: "application/x-apple-aspen-config")] }
        guard let url = URL(string: "http://\(LocalIdentity.host):\(port)\(path)") else { throw InstallError.server("Its address isn't valid.") }
        self.url = url
    }

    public func stop() { server.stop() }
}
