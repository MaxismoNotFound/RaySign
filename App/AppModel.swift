import RaySignKit
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, library, updates, search, settings

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house"
        case .library: "books.vertical"
        case .updates: "arrow.triangle.2.circlepath"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        }
    }

    /// The order saved under `Preference.tabOrder`. Tabs it doesn't mention come last, so none can get lost.
    static func ordered(by saved: String) -> [AppTab] {
        let tabs = saved.split(separator: ",").compactMap { AppTab(rawValue: String($0)) }
        return tabs + allCases.filter { !tabs.contains($0) }
    }
}

enum SourceRoute: Hashable {
    case list
    case source(URL)
    /// `place` tells the rows apart that one screen can have for the same app, so the zoom starts at the right one.
    case app(source: URL, id: String, place: String = "")
}

struct PickedFile {
    let fileName: String
    let data: Data
}

/// A certificate the user is importing. It has no file yet when they start from the Certificates page.
struct PendingCertificate: Identifiable {
    let id = UUID()
    var file: PickedFile?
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
    let dylibs: DylibManager
    let sources: SourceManager
    let downloads: DownloadCenter
    let signing: SigningSession
    let installing: InstallSession
    let appStore = AppStoreListings()
    let selfUpdater: SelfUpdater

    var tab = AppTab.home
    var showsSigning = false
    /// The signed app whose install screen is open. Not in the button that opens it, which can disappear
    /// when the installation ends and would close the screen.
    var installRecord: SigningRecord?
    var pendingCertificate: PendingCertificate?
    var pendingSource: PendingSource?
    var notice: Notice?
    private(set) var isImporting = false

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

    static let osVersion: AppVersion = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // Three plain numbers always parse.
        return AppVersion("\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")!
    }()

    init(layout: StorageLayout, secrets: any SecretStore = KeychainSecretStore(), loader: any SourceLoading = SourceLoader()) {
        certificates = CertificateManager(layout: layout, secrets: secrets)
        profiles = ProfileManager(layout: layout)
        library = LibraryManager(layout: layout)
        dylibs = DylibManager(layout: layout)
        sources = SourceManager(layout: layout, loader: loader)
        selfUpdater = SelfUpdater(version: Self.version, osVersion: Self.osVersion, loader: loader)
        downloads = DownloadCenter(library: library)
        signing = SigningSession(certificates: certificates, profiles: profiles, library: library, dylibs: dylibs)
        installing = InstallSession(library: library)
        let problems = [certificates.loadProblem, profiles.loadProblem, library.loadProblem, dylibs.loadProblem, sources.loadProblem].compactMap { $0 }
        if !problems.isEmpty { notice = Notice(title: "Some saved data couldn't be read", message: problems.joined(separator: "\n\n")) }
    }

    var updates: UpdateReport {
        UpdateFinder.find(library: library.apps, sources: sources.sources, catalogs: sources.catalogs, osVersion: Self.osVersion)
    }

    /// Refreshes the sources and looks for a newer RaySign.
    func checkForUpdates() async {
        async let sources: Void = sources.refreshAll()
        async let raySign: Void = selfUpdater.check()
        _ = await (sources, raySign)
    }

    /// Whether there is a signed file to install.
    func canInstall(_ record: SigningRecord) -> Bool { record.isSigned && library.signedIPA(for: record) != nil }

    /// The newest signed copy that iOS would still accept, so the app doesn't have to be signed again.
    func installable(_ app: LibraryApp) -> SigningRecord? {
        app.history.first { record in
            canInstall(record)
                && profiles.profiles.first { $0.id == record.configuration.profileID }?.isExpired() != true
        }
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

    func importIPA(_ url: URL) async {
        isImporting = true
        defer { isImporting = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            try await library.add(url)
            tab = .library
        } catch {
            report("The app couldn't be imported", error)
        }
    }

    func openCertificate(_ url: URL) {
        do {
            pendingCertificate = PendingCertificate(file: try pickedFile(url))
        } catch {
            report("The certificate couldn't be opened", error)
        }
    }

    func pickedFile(_ url: URL) throws -> PickedFile {
        PickedFile(fileName: url.lastPathComponent, data: try Self.read(url, limit: 5 << 20))
    }

    /// Stores nothing unless both files are readable and belong together.
    func addCertificate(p12: Data, password: String, nickname: String, profile: Data?) throws {
        try certificates.add(p12: p12, password: password, nickname: nickname, profile: profile.map(ProvisioningProfile.init))
        if let profile { try profiles.add(profile) }
    }

    /// Also removes its profiles, except those that another imported certificate uses.
    func removeCertificate(_ record: CertificateRecord) throws {
        try certificates.remove(record.id)
        for profile in profiles.profiles(containing: record.summary.fingerprint) where !hasCertificate(profile) {
            try profiles.remove(profile.id)
        }
    }

    func hasCertificate(_ profile: ProvisioningProfile) -> Bool {
        certificates.records.contains { profile.contains(certificateFingerprint: $0.summary.fingerprint) }
    }

    /// With a `certificate`, accepts only profiles that include it.
    func importProfiles(_ urls: [URL], for certificate: CertificateRecord? = nil) {
        var failures: [String] = []
        for url in urls {
            do {
                let data = try pickedFile(url).data
                if let certificate, try !ProvisioningProfile(data: data).contains(certificateFingerprint: certificate.summary.fingerprint) {
                    throw CertificateError.notInProfile
                }
                try profiles.add(data)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { notice = Notice(title: "Some profiles weren't imported", message: failures.joined(separator: "\n")) }
    }

    /// The app that is being signed gets the new libraries at once.
    func importDylibs(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            do { signing.setDylib(try dylibs.add(url), isUsed: true) } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { notice = Notice(title: "Some dylibs weren't imported", message: failures.joined(separator: "\n")) }
    }

    func removeDylib(_ name: String) {
        do {
            try dylibs.remove(name)
            signing.setDylib(name, isUsed: false)
        } catch {
            report("The dylib couldn't be removed", error)
        }
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= limit else { throw CocoaError(.fileReadTooLarge) }
        return try Data(contentsOf: url)
    }

    // MARK: Navigation

    /// Opens the signing screen with the choices in `configuration`, or those used last time for this app or another version of it.
    func startSigning(_ app: LibraryApp, configuration: SigningConfiguration? = nil) {
        signing.select(app, configuration: configuration ?? app.lastConfiguration ?? previousConfiguration(app))
        showsSigning = true
    }

    /// Downloads the app and signs it with the choices of the last time. The signing screen waits for the user
    /// when one of them is gone, such as the certificate, or doesn't work any more.
    func resign(_ app: LibraryApp, from redownload: Redownload) {
        downloads.start(redownload.url, app: redownload.app, source: redownload.source, restoring: app.id) { [self] in sign($0, like: app.lastConfiguration) }
    }

    /// Downloads the newer version and signs it like the version before. Until it is signed, the updates page lists it.
    func update(_ listed: ListedApp, to version: SourceVersion) {
        guard let url = version.downloadURL else { return }
        downloads.start(url, app: listed.app, source: listed.source) { [self] in signUpdate($0) }
    }

    func signUpdate(_ app: LibraryApp) { sign(app, like: previousConfiguration(app)) }

    /// How another version of the app was signed last.
    private func previousConfiguration(_ app: LibraryApp) -> SigningConfiguration? {
        library.history.first { $0.app.metadata.bundleIdentifier == app.metadata.bundleIdentifier && $0.record.signedApp != nil }?.record.configuration
    }

    private func sign(_ app: LibraryApp, like last: SigningConfiguration?) {
        // Another screen now has the button to sign it, so nothing the user is doing has to be interrupted.
        guard !showsSigning, installRecord == nil, !signing.isRunning else { return }
        startSigning(app, configuration: last)
        if let last, signing.matches(last) {
            signing.start(requiresAuthentication: UserDefaults.standard.bool(forKey: Preference.requiresAuthentication))
        }
    }
}
