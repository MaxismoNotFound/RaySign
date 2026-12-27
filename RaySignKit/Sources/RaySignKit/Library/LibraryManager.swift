import Foundation
import Observation

public enum LibraryError: LocalizedError, Equatable {
    case unexpectedApp(expected: String, found: String)

    public var errorDescription: String? {
        switch self {
        case .unexpectedApp(let expected, let found):
            "The download was rejected: the source lists \(expected), but the file contains \(found)."
        }
    }
}

/// Apps the user imported, with their files and signing history.
@MainActor @Observable
public final class LibraryManager {
    /// Newest import first.
    public private(set) var apps: [LibraryApp] = []
    public private(set) var loadProblem: String?

    private let file: VersionedFile<[LibraryApp]>
    private let layout: StorageLayout

    public init(layout: StorageLayout) {
        self.layout = layout
        file = VersionedFile(url: layout.library)
        do { apps = try file.load() ?? [] } catch { loadProblem = error.localizedDescription }
    }

    public func app(_ id: UUID) -> LibraryApp? { apps.first { $0.id == id } }

    /// Signing attempts across all apps, newest first.
    public var history: [(app: LibraryApp, record: SigningRecord)] {
        apps.flatMap { app in app.history.map { (app: app, record: $0) } }.sorted { $0.record.date > $1.record.date }
    }

    // MARK: Files

    /// Nil when only the record was kept.
    public func ipa(for app: LibraryApp) -> URL? { existing(importedURL(app.id)) }
    public func signedIPA(for record: SigningRecord) -> URL? { existing(signedURL(record.id)) }
    public func icon(for app: LibraryApp) -> URL? { existing(iconURL(app.id)) }
    /// Where the engine writes the result of a new signing record.
    public func signedURL(_ recordID: UUID) -> URL { layout.signedFolder.appendingPathComponent("\(recordID.uuidString).ipa") }

    /// Bytes used by imported and signed IPAs.
    public var storageUsed: Int64 {
        (apps.map { importedURL($0.id) } + apps.flatMap(\.history).map { signedURL($0.id) }).reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private func importedURL(_ id: UUID) -> URL { layout.importedFolder.appendingPathComponent("\(id.uuidString).ipa") }
    private func iconURL(_ id: UUID) -> URL { layout.iconFolder.appendingPathComponent("\(id.uuidString).png") }
    private func existing(_ url: URL) -> URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }

    // MARK: Changes

    /// Copies an IPA into the library. The same file imported twice gives the existing entry.
    /// `expectedIdentifier` guards downloads against a source that serves a different app than it lists.
    /// `restoring` is an entry without its IPA: another file of the same version takes its place and keeps its history.
    @discardableResult
    public func add(_ url: URL, origin: AppOrigin? = nil, expectedIdentifier: String? = nil, restoring recordID: UUID? = nil) async throws -> LibraryApp {
        let newID = UUID()
        let target = importedURL(newID)
        let (inspection, digest) = try await Self.copyAndInspect(url, to: target)
        do {
            let metadata = inspection.metadata
            if let expectedIdentifier, expectedIdentifier != metadata.bundleIdentifier {
                throw LibraryError.unexpectedApp(expected: expectedIdentifier, found: metadata.bundleIdentifier)
            }
            if let index = apps.firstIndex(where: { $0.digest == digest }) {
                if ipa(for: apps[index]) == nil {
                    try FileManager.default.moveItem(at: target, to: importedURL(apps[index].id))
                } else {
                    try FileManager.default.removeItem(at: target)
                }
                return apps[index]
            }
            let old = recordID.flatMap(app).flatMap { old in
                ipa(for: old) == nil && old.metadata.bundleIdentifier == metadata.bundleIdentifier && old.metadata.version == metadata.version ? old : nil
            }
            let id = old?.id ?? newID
            if let icon = inspection.icon {
                try FileManager.default.createDirectory(at: layout.iconFolder, withIntermediateDirectories: true)
                try icon.write(to: iconURL(id), options: .atomic)
            }
            var app = LibraryApp(
                id: id, metadata: metadata, nested: inspection.nested, isEncrypted: inspection.isEncrypted,
                archiveSize: inspection.archiveSize, digest: digest, importedAt: Date(), origin: origin
            )
            app.history = old?.history ?? []
            app.installation = old?.installation
            try update([app] + apps.filter { $0.id != id })
            if old != nil { try FileManager.default.moveItem(at: target, to: importedURL(id)) }
            return app
        } catch {
            for url in [target, iconURL(newID)] { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    public func record(_ record: SigningRecord, for id: UUID) throws {
        try change(id) { $0.history.insert(record, at: 0) }
    }

    public func removeRecord(_ recordID: UUID, from id: UUID) throws {
        try removeFile(signedURL(recordID))
        try change(id) { $0.history.removeAll { $0.id == recordID } }
    }

    /// `keepingRecord` frees the space but keeps the app's metadata, history and update tracking.
    public func remove(_ id: UUID, keepingRecord: Bool) throws {
        guard let app = app(id) else { return }
        for record in app.history { try removeFile(signedURL(record.id)) }
        try removeFile(importedURL(id))
        guard !keepingRecord else {
            try change(id) { _ in }
            return
        }
        try removeFile(iconURL(id))
        try update(apps.filter { $0.id != id })
    }

    /// `identifier` is the one the installed app has, or nil when the app was deleted from the device.
    public func setInstalled(_ id: UUID, as identifier: String?) throws {
        try update(apps.map { app in
            var app = app
            if app.id == id {
                app.installation = identifier.map { Installation(date: Date(), bundleIdentifier: $0) }
            } else if let identifier, app.installation?.bundleIdentifier == identifier {
                // iOS replaced it, for example with a newer version.
                app.installation = nil
            }
            return app
        })
    }

    public func cleanUpAfterSigning(_ id: UUID, _ cleanup: Cleanup) throws {
        guard cleanup != .nothing else { return }
        try removeFile(importedURL(id))
        try change(id) { _ in }
    }

    public func cleanUpAfterInstalling(_ id: UUID, _ cleanup: Cleanup) throws {
        switch cleanup {
        case .nothing, .original: break
        case .files: try remove(id, keepingRecord: true)
        case .everything: try remove(id, keepingRecord: false)
        }
    }

    private func change(_ id: UUID, _ edit: (inout LibraryApp) -> Void) throws {
        var apps = apps
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        edit(&apps[index])
        try update(apps)
    }

    private func update(_ apps: [LibraryApp]) throws {
        try file.save(apps)
        self.apps = apps
    }

    private func removeFile(_ url: URL) throws {
        if existing(url) != nil { try FileManager.default.removeItem(at: url) }
    }

    /// Runs off the main actor: large IPAs take a while to copy and hash.
    private nonisolated static func copyAndInspect(_ url: URL, to target: URL) async throws -> (IPAInspection, String) {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            let inspection = try IPAInspector.inspect(target)
            let digest = try FileHashing.digests(of: target).sha256
            return (inspection, digest.map { String(format: "%02x", $0) }.joined())
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }
}
