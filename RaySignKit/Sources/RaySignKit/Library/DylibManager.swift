import Foundation
import Observation

/// Dynamic libraries the user imported to add to apps while signing. The file name identifies one.
@MainActor @Observable
public final class DylibManager {
    public private(set) var names: [String] = []
    public private(set) var loadProblem: String?

    private let folder: URL

    public init(layout: StorageLayout) {
        folder = layout.dylibFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".dylib") }.sorted()
        } catch {
            loadProblem = error.localizedDescription
        }
    }

    /// Importing a library with the same name replaces the stored one.
    @discardableResult
    public func add(_ file: URL) throws -> String {
        let name = file.deletingPathExtension().lastPathComponent + ".dylib"
        let data = try Data(contentsOf: file)
        guard let slices = try? MachOFile(data).slices, slices.allSatisfy(\.isLibrary), slices.contains(where: \.isARM64) else {
            throw MachOError.notALibrary
        }
        guard !slices.contains(where: \.isEncrypted) else { throw MachOError.encrypted }
        try data.write(to: url(for: name), options: .atomic)
        names = Set(names + [name]).sorted()
        return name
    }

    public func remove(_ name: String) throws {
        try FileManager.default.removeItem(at: url(for: name))
        names.removeAll { $0 == name }
    }

    public func url(for name: String) -> URL { folder.appendingPathComponent(name) }
}
