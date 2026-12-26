import RaySignKit
import SwiftUI

enum AppTab: Hashable { case home, sign, sources, updates, settings }

enum SourceRoute: Hashable {
    case source(URL)
    case app(source: URL, id: String)
}

/// A file the user picked or opened that needs one more step.
struct PendingCertificate: Identifiable {
    let id = UUID()
    let fileName: String
    let data: Data
}

struct PendingSource: Identifiable {
    let id = UUID()
    let text: String
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Connects the package's managers and holds navigation that crosses tabs.
@MainActor @Observable
final class AppModel {
    let certificates: CertificateManager
    let profiles: ProfileManager
    let library: LibraryManager
    let sources: SourceManager
    let downloads: DownloadCenter
    let signing: SigningSession

    var tab = AppTab.home
    var sourcesPath: [SourceRoute] = []
    var updatesPath: [String] = []
    var showsLibrary = false
    var pendingCertificate: PendingCertificate?
    var pendingSource: PendingSource?
    var notice: Notice?
    private(set) var isImporting = false

    static let osVersion: AppVersion = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // Three plain numbers always parse.
        return AppVersion("\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")!
    }()

    init(layout: StorageLayout, secrets: any SecretStore = KeychainSecretStore(), loader: any SourceLoading = SourceLoader()) {
        certificates = CertificateManager(layout: layout, secrets: secrets)
        profiles = ProfileManager(layout: layout)
        library = LibraryManager(layout: layout)
        sources = SourceManager(layout: layout, loader: loader)
        downloads = DownloadCenter(library: library)
        signing = SigningSession(certificates: certificates, profiles: profiles, library: library)
        let problems = [certificates.loadProblem, profiles.loadProblem, library.loadProblem, sources.loadProblem].compactMap { $0 }
        if !problems.isEmpty { notice = Notice(title: "Some saved data couldn't be read", message: problems.joined(separator: "\n\n")) }
    }

    var updates: UpdateReport {
        UpdateFinder.find(library: library.apps, sources: sources.sources, catalogs: sources.catalogs, osVersion: Self.osVersion)
    }

    /// The certificate that stays valid longest.
    var primaryCertificate: CertificateRecord? {
        certificates.records.max { rank($0) < rank($1) }
    }

    private func rank(_ record: CertificateRecord) -> (Int, Date) {
        let status = record.summary.status()
        return (status == .valid || status == .expiringSoon ? 1 : 0, record.summary.validUntil)
    }

    func report(_ title: String, _ error: any Error) {
        if error is CancellationError { return }
        notice = Notice(title: title, message: error.localizedDescription)
    }

    // MARK: Opening files and links

    func open(_ url: URL) {
        showsLibrary = false
        guard url.isFileURL else {
            // A link may only suggest a source; the user decides whether to add it.
            pendingSource = PendingSource(text: url.absoluteString)
            return
        }
        switch url.pathExtension.lowercased() {
        case "ipa": Task { await importIPA(url) }
        case "p12", "pfx": openCertificate(url)
        case "mobileprovision", "mobileprovisioning": importProfiles([url])
        default: notice = Notice(title: "Unsupported file", message: "RaySign opens .ipa, .p12 and .mobileprovision files.")
        }
    }

    @discardableResult
    func importIPA(_ url: URL) async -> LibraryApp? {
        isImporting = true
        defer { isImporting = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let app = try await library.add(url)
            signing.select(app)
            tab = .sign
            return app
        } catch {
            report("The app couldn't be imported", error)
            return nil
        }
    }

    func openCertificate(_ url: URL) {
        do {
            pendingCertificate = PendingCertificate(fileName: url.lastPathComponent, data: try Self.read(url, limit: 5 << 20))
        } catch {
            report("The certificate couldn't be opened", error)
        }
    }

    func importProfiles(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            do { try profiles.add(Self.read(url, limit: 5 << 20)) } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { notice = Notice(title: "Some profiles weren't imported", message: failures.joined(separator: "\n")) }
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= limit else { throw CocoaError(.fileReadTooLarge) }
        return try Data(contentsOf: url)
    }

    // MARK: Navigation

    func startSigning(_ app: LibraryApp) {
        signing.select(app)
        showsLibrary = false
        tab = .sign
    }

    func showInSources(source: URL, app: String) {
        sourcesPath = [.source(source), .app(source: source, id: app)]
        tab = .sources
    }
}
