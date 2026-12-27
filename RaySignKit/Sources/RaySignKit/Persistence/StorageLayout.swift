import Foundation

/// Where RaySign keeps its files. Everything lives in one folder that is excluded from backups,
/// because IPAs are large and certificates never leave the device.
public struct StorageLayout: Sendable {
    public let root: URL

    public init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = root
        try folder.setResourceValues(values)
    }

    public static func standard() throws -> StorageLayout {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try StorageLayout(root: support.appendingPathComponent("RaySign", isDirectory: true))
    }

    var certificates: URL { root.appendingPathComponent("certificates.json") }
    var library: URL { root.appendingPathComponent("library.json") }
    var sources: URL { root.appendingPathComponent("sources.json") }
    var profileFolder: URL { root.appendingPathComponent("Profiles", isDirectory: true) }
    var dylibFolder: URL { root.appendingPathComponent("Dylibs", isDirectory: true) }
    var catalogFolder: URL { root.appendingPathComponent("Catalogs", isDirectory: true) }
    var iconFolder: URL { root.appendingPathComponent("Icons", isDirectory: true) }
    var importedFolder: URL { root.appendingPathComponent("Imported", isDirectory: true) }
    var signedFolder: URL { root.appendingPathComponent("Signed", isDirectory: true) }
}
