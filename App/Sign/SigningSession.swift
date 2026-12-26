@_spi(Testing) import RaySignKit
import SwiftUI

/// What the user has chosen on the Sign tab, and the signing run itself.
@MainActor @Observable
final class SigningSession {
    enum State {
        case editing
        case running(SigningProgress?)
        case finished(SigningRecord)
        case failed(String)
    }

    private(set) var appID: UUID?
    var certificateID: UUID? { didSet { if oldValue != certificateID { chooseMatchingProfile() } } }
    var profileID: String?
    var options = SigningOptions()
    private(set) var state = State.editing

    private let certificates: CertificateManager
    private let profiles: ProfileManager
    private let library: LibraryManager
    private let engine = SigningEngine()
    private var task: Task<Void, Never>?

    #if RAYSIGN_UITEST
    private let requiresAppleTrust = false
    #else
    private let requiresAppleTrust = true
    #endif

    init(certificates: CertificateManager, profiles: ProfileManager, library: LibraryManager) {
        self.certificates = certificates
        self.profiles = profiles
        self.library = library
    }

    var app: LibraryApp? { appID.flatMap(library.app) }
    var certificate: CertificateRecord? { certificates.records.first { $0.id == certificateID } }
    var profile: ProvisioningProfile? { profiles.profiles.first { $0.id == profileID } }
    var isRunning: Bool { if case .running = state { true } else { false } }

    private var otherProfiles: [ProvisioningProfile] { profiles.profiles.filter { $0.id != profileID } }

    var issues: [CompatibilityIssue] {
        guard let app, let certificate, let profile else { return [] }
        return CompatibilityChecker.check(
            app: app, certificate: certificate.summary, profile: profile, additionalProfiles: otherProfiles,
            options: options, at: Date(), requiresAppleTrust: requiresAppleTrust
        )
    }

    var canSign: Bool {
        guard let app, certificate != nil, profile != nil, !isRunning, library.ipa(for: app) != nil else { return false }
        return !issues.contains { $0.severity == .error }
    }

    // MARK: Choosing

    /// Selects an app and brings back the choices used for it last time.
    func select(_ app: LibraryApp) { select(app, configuration: app.lastConfiguration) }

    func select(_ app: LibraryApp, configuration: SigningConfiguration?) {
        guard !isRunning else { return }
        state = .editing
        appID = app.id
        options = configuration?.options ?? SigningOptions()
        if let configuration, certificates.records.contains(where: { $0.id == configuration.certificateID }) {
            certificateID = configuration.certificateID
        } else if certificate == nil {
            certificateID = certificates.records.first { $0.summary.status() == .valid }?.id ?? certificates.records.first?.id
        }
        if let configuration, profiles.profiles.contains(where: { $0.id == configuration.profileID }) {
            profileID = configuration.profileID
        } else {
            chooseMatchingProfile()
        }
    }

    func reset() {
        guard !isRunning else { return }
        state = .editing
    }

    /// Prefers a valid profile that includes the certificate and covers the app; exact matches before wildcards.
    private func chooseMatchingProfile() {
        guard let certificate else { return }
        let identifier = options.bundleIdentifier ?? app?.metadata.bundleIdentifier
        func rank(_ profile: ProvisioningProfile) -> Int {
            (profile.isExpired() ? 0 : 4) + (identifier.map(profile.covers) == true ? 2 : 0) + (profile.isWildcard ? 0 : 1)
        }
        profileID = profiles.profiles(containing: certificate.summary.fingerprint).max { rank($0) < rank($1) }?.id
    }

    // MARK: Signing

    func removeLeftovers() async {
        guard !isRunning else { return }
        // Only temporary files: the system clears them too, so a failure here needs no message.
        try? await engine.removeLeftovers()
    }

    func start(requiresAuthentication: Bool) {
        guard canSign, let app, let certificate, let profile, let ipa = library.ipa(for: app) else { return }
        state = .running(nil)
        let configuration = SigningConfiguration(certificateID: certificate.id, profileID: profile.id, options: options)
        let recordID = UUID()
        func record(_ outcome: SigningRecord.Outcome) -> SigningRecord {
            SigningRecord(id: recordID, configuration: configuration, certificateName: certificate.summary.commonName, profileName: profile.name, outcome: outcome)
        }

        task = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                if requiresAuthentication { try await DeviceOwner.authenticate("Use your signing certificate") }
                var request = SigningRequest(
                    ipa: ipa, identity: try certificates.identity(for: certificate.id), profile: profile,
                    additionalProfiles: otherProfiles, options: options, output: library.signedURL(recordID)
                )
                request.requiresAppleTrust = requiresAppleTrust
                let result = try await run(request)
                let finished = record(.succeeded(SignedApp(result)))
                try library.record(finished, for: app.id)
                state = .finished(finished)
            } catch is CancellationError {
                state = .editing
            } catch {
                state = .failed(error.localizedDescription)
                do { try library.record(record(.failed(error.localizedDescription)), for: app.id) } catch {
                    state = .failed(error.localizedDescription)
                }
            }
        }
    }

    func cancel() { task?.cancel() }

    private func run(_ request: SigningRequest) async throws -> SigningResult {
        // Only the newest step matters to the screen, so older ones are dropped.
        let (steps, continuation) = AsyncStream.makeStream(of: SigningProgress.self, bufferingPolicy: .bufferingNewest(1))
        let display = Task { for await step in steps { if isRunning { state = .running(step) } } }
        defer { continuation.finish(); display.cancel() }
        return try await engine.sign(request) { continuation.yield($0) }
    }
}
