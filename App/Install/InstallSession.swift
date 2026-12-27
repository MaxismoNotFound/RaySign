import AVFoundation
import RaySignKit
import SwiftUI

/// The installation that is under way. It belongs to the app and not to a screen, because iOS goes on
/// fetching after the user has closed the screen or gone to the Home Screen.
@MainActor @Observable
final class InstallSession {
    enum State: Equatable {
        case preparing, waiting, sending(Double)
        /// iOS has the whole app and installs it.
        case installing(Double)
        case installed
        /// iOS has the whole app, but doesn't report how the installation goes.
        case sent
        case failed(String)
    }

    private(set) var state = State.preparing
    /// iOS has the whole app, so RaySign's part is done.
    var isHandedOver: Bool {
        switch state {
        case .installing, .installed, .sent: true
        case .preparing, .waiting, .sending, .failed: false
        }
    }
    /// What happened so far, to show where an installation got stuck.
    private(set) var log: [String] = []
    /// iOS had time to start, but hasn't asked RaySign for the app.
    private(set) var isTakingLong = false
    /// The app is RaySign itself. iOS doesn't replace an app while it runs, so RaySign closes once iOS has all of it.
    private(set) var replacesRaySign = false

    private var record: SigningRecord?
    private var appID: UUID?
    private var install: AppInstall?
    private var task: Task<Void, Never>?
    private var attempt = 0
    private var lastActivity = Date()
    private let library: LibraryManager
    private let background = BackgroundActivity()

    init(library: LibraryManager) { self.library = library }

    /// Whether iOS can still fetch this signed app, so that opening its screen again must not start over.
    func isActive(for record: SigningRecord) -> Bool { self.record?.id == record.id && install != nil }

    func start(_ record: SigningRecord) {
        guard let app = library.apps.first(where: { $0.history.contains { $0.id == record.id } }),
              let signed = record.signedApp, let ipa = library.signedIPA(for: record) else { return }
        // The same app is wanted again, so its files must stay.
        end(cleansUp: app.id != appID)
        self.record = record
        appID = app.id
        replacesRaySign = signed.metadata.bundleIdentifier == Bundle.main.bundleIdentifier
        state = .preparing
        log = []
        attempt += 1
        let attempt = attempt
        task = Task {
            do {
                let new = try AppInstall(
                    ipa: ipa, app: signed.metadata,
                    onProgress: { sent in Task { @MainActor in self.advance(to: sent, attempt) } },
                    onEvent: { line in Task { @MainActor in self.note(line, attempt) } }
                )
                install = new
                note("RaySign's server runs", attempt)
                try await new.checkService()
                guard !Task.isCancelled else { return }
                note("api.palera.in answered", attempt)
                if !background.begin() { note("RaySign can't stay awake in the background", attempt) }
                state = .waiting
                let isAccepted = await UIApplication.shared.open(new.installerURL)
                note(isAccepted ? "iOS was asked to install" : "iOS refused to open its installer", attempt)
                try await waitUntilInstalled(signed.metadata.bundleIdentifier)
                guard isHandedOver else { return fail("iOS stopped asking for the app. The details show how far it got.") }
                end(cleansUp: true)
                if replacesRaySign { quit() }
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
    }

    /// Closing the screen before iOS asked anything cancels the attempt, so the installer never opens after that.
    func screenClosed() {
        if state == .preparing { end(cleansUp: false) }
    }

    func openSafari() {
        guard let install else { return }
        note("Safari was opened", attempt)
        UIApplication.shared.open(install.safariURL)
    }

    private func waitUntilInstalled(_ bundleIdentifier: String) async throws {
        var progress = SystemInstallProgress()
        while true {
            try await Task.sleep(for: .seconds(0.5))
            if replacesRaySign, isHandedOver {
                // iOS may read a part again after the last one.
                if Date().timeIntervalSince(lastActivity) > 3 { return }
                continue
            }
            let fraction = await SystemApps.installProgress(bundleIdentifier)
            try Task.checkCancellation()
            // Pauses while iOS still fetches the app say nothing about the end of the installation. Its reports
            // do count: a small app can be installed before the next one.
            let reading = isHandedOver || fraction != nil ? progress.read(fraction) : .unknown
            if isHandedOver {
                switch reading {
                case .unknown: break
                case .installing(let share):
                    if state != .installing(share) { lastActivity = Date() }
                    state = .installing(share)
                case .ended:
                    note("iOS finished", attempt)
                    state = .installed
                    return
                }
            }
            let idle = Date().timeIntervalSince(lastActivity)
            isTakingLong = state == .waiting && idle > 20
            // iOS may read parts again after the last one, and the user may leave its question open for a while.
            if idle > (isHandedOver ? 60 : 300) {
                // iOS paused it, or stopped reporting.
                if isHandedOver { state = .sent }
                return
            }
        }
    }

    private func quit() {
        // Goes to the Home Screen first, as a sudden end looks like a crash. Apple has no public way to do it.
        let suspend = NSSelectorFromString("suspend")
        if UIApplication.shared.responds(to: suspend) { UIApplication.shared.perform(suspend) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { exit(0) }
    }

    private func advance(to sent: Double, _ attempt: Int) {
        guard attempt == self.attempt, install != nil else { return }
        lastActivity = Date()
        // Reports can arrive out of order, and iOS may read a part again after the last one.
        if isHandedOver { return }
        if case .sending(let current) = state, sent < current { return }
        // The last byte has left RaySign, and iOS begins with the installation only now.
        state = sent < 1 ? .sending(sent) : .installing(0)
    }

    private func note(_ line: String, _ attempt: Int) {
        guard attempt == self.attempt else { return }
        lastActivity = Date()
        isTakingLong = false
        log.append("\(Date().formatted(date: .omitted, time: .standard)) \(line)")
    }

    private func fail(_ reason: String) {
        end(cleansUp: false)
        state = .failed(reason)
    }

    private func end(cleansUp: Bool) {
        task?.cancel()
        task = nil
        // Once is enough. Later, cleaning up could delete a newer copy of the same app.
        let isFinished = install != nil && isHandedOver
        install?.stop()
        install = nil
        isTakingLong = false
        background.end()
        guard isFinished, let appID else { return }
        // Only the category in the library depends on this, and the user can change it there.
        if let app = record?.signedApp { try? library.setInstalled(appID, as: app.metadata.bundleIdentifier) }
        // Files that can't be deleted stay visible in the library's storage.
        if cleansUp { try? library.cleanUpAfterInstalling(appID, Preference.activeCleanup) }
    }
}

/// What only LaunchServices knows about other apps. Apple has no public way to ask; Feather uses the same one.
enum SystemApps {
    private static func workspace(_ action: Selector) -> NSObject? {
        let current = NSSelectorFromString("defaultWorkspace")
        guard let type = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type, type.responds(to: current),
              let workspace = type.perform(current)?.takeUnretainedValue() as? NSObject, workspace.responds(to: action) else { return nil }
        return workspace
    }

    /// Opens another app. False when iOS doesn't have it, or is still installing it.
    @MainActor static func open(_ bundleIdentifier: String) -> Bool {
        let action = NSSelectorFromString("openApplicationWithBundleID:")
        guard let workspace = workspace(action) else { return false }
        typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
        return unsafeBitCast(workspace.method(for: action), to: Open.self)(workspace, action, bundleIdentifier as NSString)
    }

    /// How far iOS is with fetching and installing an app, from 0 to 1. Nil when it isn't doing either. The
    /// answer comes from another process, so this waits for it off the main actor.
    nonisolated static func installProgress(_ bundleIdentifier: String) async -> Double? {
        let action = NSSelectorFromString("installProgressForBundleID:makeSynchronous:")
        guard let workspace = workspace(action) else { return nil }
        typealias Read = @convention(c) (NSObject, Selector, NSString, Bool) -> Progress?
        return unsafeBitCast(workspace.method(for: action), to: Read.self)(workspace, action, bundleIdentifier as NSString, true)?.fractionCompleted
    }
}

/// iOS suspends an app about 30 seconds after the user leaves it, and with it the server that iOS itself is
/// downloading from. An app that plays audio keeps running, so RaySign plays silence during an installation.
@MainActor
private final class BackgroundActivity {
    private var task = UIBackgroundTaskIdentifier.invalid
    private var player: AVAudioPlayer?

    /// False when only the 30 seconds are available.
    func begin() -> Bool {
        end()
        task = UIApplication.shared.beginBackgroundTask { self.endTask() }
        do {
            // Mixing leaves the user's music alone.
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            self.player = player
            return player.play()
        } catch { return false }
    }

    func end() {
        endTask()
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    private func endTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }

    /// One second of silence as a WAV file: 8,000 samples of 16 bits.
    private static let silence: Data = {
        func bytes(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let samples = Data(count: 16_000)
        var file = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
        file += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8_000)) + bytes(UInt32(16_000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        return file + Data("data".utf8) + bytes(UInt32(samples.count)) + samples
    }()
}
