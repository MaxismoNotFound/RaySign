import Foundation

/// What an app says about itself in its Info.plist.
public struct AppMetadata: Codable, Hashable, Sendable {
    public let bundleIdentifier: String
    public let name: String
    public let version: String?
    public let build: String?
    public let minimumOSVersion: String?
    public let executable: String

    public init(
        bundleIdentifier: String, name: String, version: String?, build: String?,
        minimumOSVersion: String?, executable: String
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.version = version
        self.build = build
        self.minimumOSVersion = minimumOSVersion
        self.executable = executable
    }

    /// Returns nil when the property list doesn't describe a runnable bundle.
    init?(info: PropertyList, fallbackName: String) {
        guard let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty,
              let executable = info["CFBundleExecutable"] as? String, ArchivePath.isPlainFileName(executable)
        else { return nil }
        func text(_ key: String) -> String? {
            guard let value = info[key] as? String, !value.isEmpty else { return nil }
            return String(value.prefix(200))
        }
        self.init(
            bundleIdentifier: identifier,
            name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? fallbackName,
            version: text("CFBundleShortVersionString"),
            build: text("CFBundleVersion"),
            minimumOSVersion: text("MinimumOSVersion"),
            executable: executable
        )
    }
}

public struct NestedBundle: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case appExtension, watchApp, framework }

    /// Path relative to the app folder.
    public let path: String
    public let bundleIdentifier: String
    public let name: String
    public let kind: Kind

    public var id: String { path }
    public var needsProfile: Bool { kind != .framework }

    /// Mirrors what `SigningOptions` removes.
    func isRemoved(by options: SigningOptions) -> Bool {
        let folder = path.prefix { $0 != "/" }
        return (options.removesExtensions && AppBundleEditor.extensionFolders.contains(String(folder)))
            || (options.removesWatchApp && AppBundleEditor.watchFolders.contains(String(folder)))
    }
}

public struct IPAInspection: Sendable {
    public let metadata: AppMetadata
    /// `Payload/Name.app`
    public let appFolder: String
    public let nested: [NestedBundle]
    /// App Store encryption, which nothing outside Apple can remove or re-sign.
    public let isEncrypted: Bool
    public let icon: Data?
    public let archiveSize: Int64
    public let installedSize: Int64
}

/// Reads facts from an IPA without extracting it.
public enum IPAInspector {
    public static func inspect(_ url: URL) throws -> IPAInspection { try inspect(ZipReader(url: url), url: url) }

    static func inspect(_ reader: ZipReader, url: URL) throws -> IPAInspection {
        let folder = try appFolder(in: reader)
        let infoPath = "\(folder)/Info.plist"
        guard let entry = reader.entry(at: infoPath), let info = try? PropertyListFile.decode(reader.data(for: entry)).0,
              let metadata = AppMetadata(info: info, fallbackName: fallbackName(folder))
        else { throw SigningError.invalidInfoPlist("Info.plist") }
        guard let executable = reader.entry(at: "\(folder)/\(metadata.executable)"), !executable.isDirectory else {
            throw SigningError.missingExecutable(metadata.executable)
        }
        let header = try reader.prefix(of: executable, count: 256 << 10)
        guard MachOFile.isMachO(header) else { throw MachOError.notMachO }

        var nested: [NestedBundle] = []
        for entry in reader.entries where entry.path.hasPrefix(folder + "/") && entry.path.hasSuffix("/Info.plist") && entry.path != infoPath {
            if let bundle = nestedBundle(entry, folder: folder, reader: reader) { nested.append(bundle) }
        }
        let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return IPAInspection(
            metadata: metadata, appFolder: folder, nested: nested.sorted { $0.path < $1.path },
            isEncrypted: try isEncrypted(executable, header: header, reader: reader),
            icon: icon(info: info, folder: folder, reader: reader),
            archiveSize: size,
            installedSize: Int64(clamping: reader.entries.reduce(UInt64(0)) { $0 + $1.uncompressedSize })
        )
    }

    private static func appFolder(in reader: ZipReader) throws -> String {
        var folders = Set<String>()
        for entry in reader.entries {
            let parts = entry.path.split(separator: "/", maxSplits: 2)
            if parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts.count == 3 || entry.isDirectory {
                folders.insert("Payload/\(parts[1])")
            }
        }
        guard let folder = folders.first else { throw SigningError.noApplication }
        guard folders.count == 1 else { throw SigningError.multipleApplications }
        return folder
    }

    private static func fallbackName(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func nestedBundle(_ entry: ZipEntry, folder: String, reader: ZipReader) -> NestedBundle? {
        let path = String(entry.path.dropFirst(folder.count + 1).dropLast("/Info.plist".count))
        let kind: NestedBundle.Kind
        switch (path as NSString).pathExtension.lowercased() {
        case "appex": kind = .appExtension
        case "app": kind = .watchApp
        case "framework": kind = .framework
        default: return nil
        }
        // Damaged nested bundles are reported when signing starts; here they are only left out of the list.
        guard let info = try? PropertyListFile.decode(reader.data(for: entry)).0,
              let metadata = AppMetadata(info: info, fallbackName: fallbackName(path)) else { return nil }
        return NestedBundle(path: path, bundleIdentifier: metadata.bundleIdentifier, name: metadata.name, kind: kind)
    }

    /// A universal binary's later slices can start far into the file, so those are read in full.
    private static func isEncrypted(_ entry: ZipEntry, header: Data, reader: ZipReader) throws -> Bool {
        if MachOFile.isEncrypted(prefix: header) { return true }
        guard MachOFile.isUniversal(header), entry.uncompressedSize <= 512 << 20 else { return false }
        return MachOFile.isEncrypted(prefix: try reader.data(for: entry, limit: 512 << 20))
    }

    private static func icon(info: PropertyList, folder: String, reader: ZipReader) -> Data? {
        var names: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let primary = (info[key] as? PropertyList)?["CFBundlePrimaryIcon"] as? PropertyList
            names += primary?["CFBundleIconFiles"] as? [String] ?? []
        }
        names += info["CFBundleIconFiles"] as? [String] ?? []
        if let name = info["CFBundleIconFile"] as? String { names.append(name) }
        let bases = names.map { ($0 as NSString).deletingPathExtension }.filter { !$0.isEmpty }
        let best = reader.entries.filter { entry in
            guard !entry.isDirectory, entry.path.hasPrefix(folder + "/"), entry.path.hasSuffix(".png") else { return false }
            let file = entry.path.dropFirst(folder.count + 1)
            return bases.contains { file.hasPrefix($0) }
        }.max { $0.uncompressedSize < $1.uncompressedSize }
        return best.flatMap { try? reader.data(for: $0, limit: 4 << 20) }
    }
}
