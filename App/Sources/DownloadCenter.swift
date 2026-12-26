import RaySignKit
import SwiftUI

/// Downloads the user started, one per address. They stop when the app is closed.
@MainActor @Observable
final class DownloadCenter {
    enum State {
        case running(Double)
        case failed(String)
        case finished(UUID)
    }

    private(set) var states: [URL: State] = [:]
    private var tasks: [URL: Task<Void, Never>] = [:]
    private let library: LibraryManager

    init(library: LibraryManager) { self.library = library }

    func start(_ url: URL, app: SourceApp, source: SourceRecord) {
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
                    file, origin: AppOrigin(sourceURL: source.url, sourceName: source.name), expectedIdentifier: app.bundleIdentifier
                )
                states[url] = .finished(imported.id)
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
                        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    Button("Cancel", systemImage: "xmark.circle.fill") { model.downloads.cancel(url) }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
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
