import Foundation

/// Builds and checks `_CodeSignature/CodeResources`, the list of file hashes a bundle's signature seals.
enum CodeResources {
    static let path = "_CodeSignature/CodeResources"

    static func build(for bundle: CodeBundle) throws -> Data {
        var files: PropertyList = [:]
        var files2: PropertyList = [:]
        for name in try sealedFiles(in: bundle) {
            let digests = try autoreleasepool { try FileHashing.digests(of: bundle.url.appendingPathComponent(name)) }
            let isLocalized = name.contains(".lproj/")
            files[name] = isLocalized ? ["hash": digests.sha1, "optional": true] : digests.sha1
            guard !isOmitted(name) else { continue }
            var entry: PropertyList = ["hash": digests.sha1, "hash2": digests.sha256]
            if isLocalized { entry["optional"] = true }
            files2[name] = entry
        }
        return try PropertyListFile.xml(["files": files, "files2": files2, "rules": rules, "rules2": rules2])
    }

    /// Confirms that every file is sealed with the right hash and that nothing sealed is missing.
    static func verify(_ data: Data, for bundle: CodeBundle) throws -> Int {
        guard let sealed = try PropertyListFile.decode(data).0["files2"] as? [String: PropertyList] else {
            throw SigningError.verificationFailed("The resource seal of \(bundle.url.lastPathComponent) is unreadable.")
        }
        let present = Set(try sealedFiles(in: bundle).filter { !isOmitted($0) })
        guard present == Set(sealed.keys) else {
            let difference = present.symmetricDifference(sealed.keys).sorted().first ?? ""
            throw SigningError.verificationFailed("\(bundle.url.lastPathComponent) has an unsealed or missing file: \(difference)")
        }
        for (name, entry) in sealed {
            let digests = try autoreleasepool { try FileHashing.digests(of: bundle.url.appendingPathComponent(name)) }
            guard entry["hash2"] as? Data == digests.sha256 else {
                throw SigningError.verificationFailed("\(name) changed after signing.")
            }
        }
        return sealed.count
    }

    private static func sealedFiles(in bundle: CodeBundle) throws -> [String] {
        guard let enumerator = FileManager.default.enumerator(atPath: bundle.url.path) else {
            throw CocoaError(.fileReadUnknown)
        }
        var result: [String] = []
        while let name = enumerator.nextObject() as? String {
            guard enumerator.fileAttributes?[.type] as? FileAttributeType != .typeDirectory else { continue }
            if name != path, name != bundle.executable.lastPathComponent { result.append(name) }
        }
        return result
    }

    private static func isOmitted(_ name: String) -> Bool {
        name == "Info.plist" || name == "PkgInfo" || name.hasSuffix(".DS_Store") || name.hasSuffix(".lproj/locversion.plist")
    }

    // Apple's standard rules for iOS bundles.
    private static let rules: PropertyList = [
        "^.*": true,
        "^.*\\.lproj/": ["optional": true, "weight": 1000.0],
        "^.*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0],
        "^Base\\.lproj/": ["weight": 1010.0],
        "^version.plist$": true
    ]
    private static let rules2: PropertyList = [
        "^.*": true,
        ".*\\.dSYM($|/)": ["weight": 11.0],
        "^(.*/)?\\.DS_Store$": ["omit": true, "weight": 2000.0],
        "^.*\\.lproj/": ["optional": true, "weight": 1000.0],
        "^.*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0],
        "^Base\\.lproj/": ["weight": 1010.0],
        "^Info\\.plist$": ["omit": true, "weight": 20.0],
        "^PkgInfo$": ["omit": true, "weight": 20.0],
        "^embedded\\.provisionprofile$": ["weight": 20.0],
        "^version\\.plist$": ["weight": 20.0]
    ]
}
