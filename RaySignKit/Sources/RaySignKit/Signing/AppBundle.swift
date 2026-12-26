import Foundation

/// A code bundle inside an app: the app itself, a framework, an extension or a watch app.
struct CodeBundle {
    let url: URL
    /// Path relative to the app folder. Empty for the app itself.
    let path: String
    let identifier: String
    let executable: URL

    var kind: String { url.pathExtension.lowercased() }
    /// Apps and extensions run on their own and need a provisioning profile.
    var needsProfile: Bool { kind == "app" || kind == "appex" }
}

struct AppBundleContents {
    /// Deepest bundles first and the app last: a signature seals everything inside it.
    let bundles: [CodeBundle]
    /// Binaries that aren't the main executable of any bundle, such as loose dynamic libraries.
    let looseBinaries: [URL]

    private static let bundleTypes: Set<String> = ["app", "appex", "framework", "xctest"]

    init(app: URL) throws {
        var folders = [""]
        var files: [String] = []
        guard let enumerator = FileManager.default.enumerator(atPath: app.path) else { throw SigningError.noApplication }
        while let path = enumerator.nextObject() as? String {
            if enumerator.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                if Self.bundleTypes.contains((path as NSString).pathExtension.lowercased()) { folders.append(path) }
            } else {
                files.append(path)
            }
        }

        bundles = try folders
            .sorted { ($0.split(separator: "/").count, $0) > ($1.split(separator: "/").count, $1) }
            .compactMap { try Self.bundle(app: app, path: $0) }
        let executables = Set(bundles.map(\.executable.path))
        looseBinaries = files
            // Apple signs the WatchKit stub itself; replacing its signature breaks the watch app.
            .filter { !$0.contains("_WatchKitStub/") && !$0.contains(".dSYM/") }
            .map { app.appendingPathComponent($0) }
            .filter { !executables.contains($0.path) && MachOFile.isMachO(at: $0) }
    }

    private static func bundle(app: URL, path: String) throws -> CodeBundle? {
        let url = path.isEmpty ? app : app.appendingPathComponent(path)
        let isFramework = url.pathExtension.lowercased() == "framework"
        guard let info = try? PropertyListFile.read(url.appendingPathComponent("Info.plist")) else {
            // Resource-only frameworks have nothing to sign; their files are sealed by the parent.
            if isFramework { return nil }
            throw SigningError.invalidInfoPlist(path.isEmpty ? "Info.plist" : path)
        }
        guard let name = info["CFBundleExecutable"] as? String else {
            if isFramework { return nil }
            throw SigningError.missingExecutable(path)
        }
        guard let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty, ArchivePath.isPlainFileName(name) else {
            throw SigningError.invalidInfoPlist(path.isEmpty ? "Info.plist" : path)
        }
        let executable = url.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: executable.path) else {
            throw SigningError.missingExecutable(path.isEmpty ? name : "\(path)/\(name)")
        }
        return CodeBundle(url: url, path: path, identifier: identifier, executable: executable)
    }
}

/// Applies the user's options to an extracted app and removes everything the old signature left behind.
enum AppBundleEditor {
    static let extensionFolders = ["PlugIns", "Extensions"]
    static let watchFolders = ["Watch", "WatchKitSupport2", "com.apple.WatchPlaceholder"]

    static func apply(_ options: SigningOptions, to app: URL) throws {
        let files = FileManager.default
        if options.removesExtensions {
            for folder in extensionFolders { try removeIfPresent(app.appendingPathComponent(folder)) }
        }
        if options.removesWatchApp {
            for folder in watchFolders { try removeIfPresent(app.appendingPathComponent(folder)) }
        }
        try removeOldSignatures(in: app)

        let infoURL = app.appendingPathComponent("Info.plist")
        guard files.fileExists(atPath: infoURL.path) else { throw SigningError.invalidInfoPlist("Info.plist") }
        var oldIdentifier = ""
        try PropertyListFile.update(infoURL) { info in
            oldIdentifier = info["CFBundleIdentifier"] as? String ?? ""
            if let identifier = options.bundleIdentifier { info["CFBundleIdentifier"] = identifier }
            if let name = options.displayName { info["CFBundleDisplayName"] = name }
            if let version = options.version { info["CFBundleShortVersionString"] = version }
            if let minimum = options.minimumOSVersion { info["MinimumOSVersion"] = minimum }
            if options.removesDeviceRestrictions { info["UISupportedDevices"] = nil }
            if options.enablesFileSharing {
                info["UIFileSharingEnabled"] = true
                info["LSSupportsOpeningDocumentsInPlace"] = true
            }
            return true
        }
        if let name = options.displayName { try renameLocalizations(in: app, to: name) }
        if let identifier = options.bundleIdentifier, !oldIdentifier.isEmpty, identifier != oldIdentifier {
            try renameNestedBundles(in: app, from: oldIdentifier, to: identifier)
        }
    }

    private static func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private static func removeOldSignatures(in app: URL) throws {
        let leftovers: Set<String> = ["_CodeSignature", "embedded.mobileprovision", "SC_Info", ".DS_Store"]
        guard let enumerator = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        var found: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            if leftovers.contains(url.lastPathComponent) {
                found.append(url)
                enumerator.skipDescendants()
            }
        }
        for url in found { try FileManager.default.removeItem(at: url) }
    }

    private static func renameLocalizations(in app: URL, to name: String) throws {
        let folders = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
        for folder in folders where folder.pathExtension == "lproj" {
            let strings = folder.appendingPathComponent("InfoPlist.strings")
            guard FileManager.default.fileExists(atPath: strings.path) else { continue }
            // Without this, a localized name would silently win over the one the user chose.
            try PropertyListFile.update(strings) { values in
                guard values["CFBundleDisplayName"] != nil else { return false }
                values["CFBundleDisplayName"] = name
                return true
            }
        }
    }

    /// Returns nil when `value` doesn't belong to the renamed app.
    static func renamed(_ value: String, from old: String, to new: String) -> String? {
        if value == old { return new }
        return value.hasPrefix(old + ".") ? new + value.dropFirst(old.count) : nil
    }

    /// iOS requires nested app and extension identifiers to start with the parent's identifier.
    private static func renameNestedBundles(in app: URL, from old: String, to new: String) throws {
        func renamed(_ value: Any?) -> String? {
            (value as? String).flatMap { Self.renamed($0, from: old, to: new) }
        }
        guard let enumerator = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        while let url = enumerator.nextObject() as? URL {
            guard ["app", "appex"].contains(url.pathExtension.lowercased()) else { continue }
            let info = url.appendingPathComponent("Info.plist")
            guard FileManager.default.fileExists(atPath: info.path) else { continue }
            try PropertyListFile.update(info) { values in
                var changed = false
                for key in ["CFBundleIdentifier", "WKCompanionAppBundleIdentifier"] {
                    if let value = renamed(values[key]) { values[key] = value; changed = true }
                }
                if var definition = values["NSExtension"] as? PropertyList,
                   var attributes = definition["NSExtensionAttributes"] as? PropertyList,
                   let value = renamed(attributes["WKAppBundleIdentifier"]) {
                    attributes["WKAppBundleIdentifier"] = value
                    definition["NSExtensionAttributes"] = attributes
                    values["NSExtension"] = definition
                    changed = true
                }
                return changed
            }
        }
    }
}
