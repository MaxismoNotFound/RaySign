import RaySignKit
import SwiftUI

/// Downloads the user started, one per address. They stop when the app is closed.
@MainActor @Observable
final class DownloadCenter {
    enum State {
        case running(Double)
        case failed(String)
        case finished(UUID)

        /// The same for every fraction of a running download.
        var step: Int {
            switch self {
            case .running: 1
            case .failed: 2
            case .finished: 3
            }
        }
    }

    private(set) var states: [URL: State] = [:]
    private var tasks: [URL: Task<Void, Never>] = [:]
    private let library: LibraryManager

    init(library: LibraryManager) { self.library = library }

    /// `restoring` is the library entry whose files were deleted. `onFinish` gets the app once it is in the library.
    func start(_ url: URL, app: SourceApp, source: SourceRecord, restoring: UUID? = nil, onFinish: @escaping (LibraryApp) -> Void = { _ in }) {
        guard tasks[url] == nil else { return }
        states[url] = .running(0)
        tasks[url] = Task {
            defer { tasks[url] = nil }
            do {
                let file = try await IPADownloader.download(url) { fraction in
                    Task { @MainActor in self.update(url, fraction) }
                }
                defer { try? FileManager.default.removeItem(at: file) }
                let imported = try await library.add(
                    file, origin: AppOrigin(sourceURL: source.url, sourceName: source.name), expectedIdentifier: app.bundleIdentifier, restoring: restoring
                )
                states[url] = .finished(imported.id)
                onFinish(imported)
            } catch is CancellationError {
                states[url] = nil
            } catch {
                states[url] = .failed(error.localizedDescription)
            }
        }
    }

    func cancel(_ url: URL) { tasks[url]?.cancel() }

    private func update(_ url: URL, _ fraction: Double) {
        // Late or reordered callbacks must not undo a result or move the bar backwards.
        if case .running(let current) = states[url], fraction > current { states[url] = .running(fraction) }
    }
}

struct DownloadButton: View {
    @Environment(AppModel.self) private var model
    let app: SourceApp
    let version: SourceVersion
    let source: SourceRecord

    var body: some View {
        if let url = version.downloadURL {
            switch model.downloads.states[url] {
            case nil: start(url, title: "Download IPA")
            case .running(let fraction):
                HStack(spacing: Space.medium) {
                    ProgressView(value: fraction) { Text("Downloading") } currentValueLabel: {
                        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit().contentTransition(.numericText(value: fraction))
                    }
                    Button("Cancel", systemImage: "xmark.circle.fill") { model.downloads.cancel(url) }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
                .animates(fraction)
                .buttonStyle(.borderless)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red)
                start(url, title: "Try again")
            case .finished(let id):
                if let imported = model.library.app(id) {
                    Label("In your library", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Sign this app", systemImage: "signature") { model.startSigning(imported) }
                } else {
                    start(url, title: "Download IPA")
                }
            }
        } else {
            Text("This source doesn't offer a direct download for this version.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func start(_ url: URL, title: LocalizedStringKey) -> some View {
        Button(title, systemImage: "arrow.down.circle") { model.downloads.start(url, app: app, source: source) }
    }
}

/// The short form of `DownloadButton`. Like it, this only adds the app to the library. The caller chooses the button style.
struct GetButton: View {
    @Environment(AppModel.self) private var model
    let listed: ListedApp
    /// Nil for the latest one.
    var version: SourceVersion?

    var body: some View {
        if let url = (version ?? listed.app.latest(for: AppModel.osVersion))?.downloadURL {
            DownloadControl(url: url, name: listed.app.name) {
                model.downloads.start(url, app: listed.app, source: listed.source)
            } idle: { start in
                if case .finished(let id) = model.downloads.states[url], let imported = model.library.app(id) {
                    Button("Sign") { model.startSigning(imported) }.accessibilityLabel("Sign \(listed.app.name)")
                } else {
                    Button("Get", action: start).accessibilityLabel("Get \(listed.app.name)")
                }
            }
        }
    }
}

/// Downloads an app whose files were deleted again, and signs it like the last time.
struct ResignButton: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    let redownload: Redownload

    var body: some View {
        DownloadControl(url: redownload.url, name: app.metadata.name) {
            model.resign(app, from: redownload)
        } idle: { start in
            Button("Resign", action: start).disabled(app.isEncrypted).accessibilityLabel("Download and sign \(app.metadata.name) again")
        }
    }
}

/// Downloads the newer version, and signs it like the one before.
struct UpdateButton: View {
    @Environment(AppModel.self) private var model
    let listed: ListedApp
    let version: SourceVersion

    var body: some View {
        if let url = version.downloadURL {
            DownloadControl(url: url, name: listed.app.name) {
                model.update(listed, to: version)
            } idle: { start in
                Button("Update", action: start).accessibilityLabel("Update \(listed.app.name)")
            }
        }
    }
}

/// `UpdateButton` for a version newer than the one in the library, and `GetButton` for any other.
struct OfferButton: View {
    @Environment(AppModel.self) private var model
    let listed: ListedApp
    let version: SourceVersion?

    var body: some View {
        if let version, UpdateFinder.isUpdate(version, of: listed.app.bundleIdentifier, in: model.library.apps) {
            UpdateButton(listed: listed, version: version)
        } else {
            GetButton(listed: listed, version: version)
        }
    }
}

/// The progress or the error of a download, and `idle` before and after it.
private struct DownloadControl<Idle: View>: View {
    @Environment(AppModel.self) private var model
    let url: URL
    let name: String
    let start: () -> Void
    @ViewBuilder let idle: (_ start: @escaping () -> Void) -> Idle

    var body: some View {
        let state = model.downloads.states[url]
        Group {
            switch state {
            case .running(let fraction):
                Button { model.downloads.cancel(url) } label: { DownloadRing(value: fraction) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Cancel download of \(name)")
                    .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
            case .failed(let reason):
                Menu("Failed") {
                    Section(reason) { Button("Try again", systemImage: "arrow.clockwise", action: start) }
                }
                .tint(.red)
            case .finished, nil: idle(start)
            }
        }
        .transition(.scale(0.6).combined(with: .opacity))
        .buttonBorderShape(.capsule)
        .font(.subheadline.weight(.bold))
        .animates(state?.step)
        .sensoryFeedback(.success, trigger: state?.step) { $0 == 1 && $1 == 3 }
    }
}

private struct DownloadRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            Circle().trim(from: 0, to: value).stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                .animates(value)
            Image(systemName: "stop.fill").font(.caption2)
        }
        .frame(width: 28, height: 28)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }
}
