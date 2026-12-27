import Foundation

public enum InstallError: LocalizedError, Equatable {
    case server(String)
    case service(String)

    public var errorDescription: String? {
        switch self {
        case .server(let reason): "RaySign couldn't offer the app to iOS. \(reason)"
        case .service(let reason): "The install service couldn't be reached. Check your internet connection and try again. \(reason)"
        }
    }
}

/// Offers one signed IPA to iOS's own installer. The IPA goes from this device to this device.
public final class AppInstall: Sendable {
    private let server: InstallServer
    private let ipaAddress: String
    private let manifest: URL
    /// Opening this address makes iOS ask the user whether to install the app. The app that opens it must allow
    /// insecure connections to 127.0.0.1 in its Info.plist; otherwise iOS asks, but seems never to fetch the IPA.
    public let installerURL: URL
    /// A page that opens `installerURL`, for Safari, in case iOS doesn't ask.
    public let safariURL: URL

    /// `onProgress` reports the share of the IPA that was handed to iOS. RaySign can't see what iOS does with it.
    /// `onEvent` gets a line for every step, for finding out where an installation got stuck.
    public init(
        ipa: URL, app: AppMetadata, onProgress: @escaping @Sendable (Double) -> Void, onEvent: @escaping @Sendable (String) -> Void = { _ in }
    ) throws {
        // An unguessable folder keeps web pages and other apps on this device from finding the files.
        let folder = "/\(UUID().uuidString)"
        server = InstallServer(onProgress: { path, sent in if path == folder + "/app.ipa" { onProgress(sent) } }, onEvent: onEvent)
        let port = try server.start { port in
            guard let links = Self.links(app, port, folder) else { throw InstallError.server("Its address isn't valid.") }
            return [
                folder + "/app.ipa": .init(content: .file(ipa), type: "application/octet-stream"),
                folder + "/install": .init(content: .data(Self.page(opening: links.installer)), type: "text/html; charset=utf-8")
            ]
        }
        guard let links = Self.links(app, port, folder) else { throw InstallError.server("Its address isn't valid.") }
        (ipaAddress, manifest, installerURL, safariURL) = links
    }

    deinit { server.stop() }

    /// iOS only says "Cannot connect", so RaySign finds out first whether the service answers for this app.
    public func checkService() async throws {
        let data: Data
        do {
            data = try await URLSession.shared.data(for: URLRequest(url: manifest, timeoutInterval: 15)).0
        } catch let error as URLError where error.code != .cancelled {
            throw InstallError.service(error.localizedDescription)
        }
        // A sign-in page of a public Wi-Fi network would answer too.
        guard data.range(of: Data(ipaAddress.utf8)) != nil else { throw InstallError.service("It gave an unexpected answer.") }
    }

    public func stop() { server.stop() }

    private static func links(_ app: AppMetadata, _ port: UInt16, _ folder: String) -> (ipa: String, manifest: URL, installer: URL, safari: URL)? {
        let base = "http://127.0.0.1:\(port)\(folder)"
        guard let manifest = InstallLink.manifest(for: app, ipa: base + "/app.ipa"),
              let installer = InstallLink.installer(manifest: manifest), let safari = URL(string: base + "/install") else { return nil }
        return (base + "/app.ipa", manifest, installer, safari)
    }

    /// `InstallLink` leaves no character in the address that HTML or JavaScript would read differently, except "&".
    private static func page(opening installer: URL) -> Data {
        Data("""
        <!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>RaySign</title>
        <body style="font:17px -apple-system;text-align:center;padding:20vh 24px;color-scheme:light dark">
        <p><a style="display:inline-block;padding:14px 28px;border-radius:99px;background:#c84b00;color:#fff;text-decoration:none;font-weight:600"
        href="\(installer.absoluteString.replacingOccurrences(of: "&", with: "&amp;"))">Install the app</a></p>
        <p>Tap this if iOS doesn't ask, or if its question disappears.</p>
        <script>location.href = document.querySelector("a").href</script></body></html>
        """.utf8)
    }
}
