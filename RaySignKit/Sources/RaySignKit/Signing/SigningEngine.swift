import Foundation

/// Runs the whole signing workflow. The original IPA is only ever read, and an output file appears
/// only after the signed app passed verification.
public actor SigningEngine {
    private let workspace: URL

    /// `workspace` holds temporary extracted apps. It is emptied by `removeLeftovers()`.
    public init(workspace: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Signing", isDirectory: true)) {
        self.workspace = workspace
    }

    /// Deletes work left behind when the app was closed while signing.
    public func removeLeftovers() throws {
        if FileManager.default.fileExists(atPath: workspace.path) { try FileManager.default.removeItem(at: workspace) }
    }

    public func sign(_ request: SigningRequest, progress: @escaping @Sendable (SigningProgress) -> Void) async throws -> SigningResult {
        let folder = workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Best effort: `removeLeftovers()` cleans up whatever this can't.
        defer { try? FileManager.default.removeItem(at: folder) }
        return try SigningJob(request: request, folder: folder, report: progress).run()
    }
}

private struct SigningJob {
    let request: SigningRequest
    let folder: URL
    let report: @Sendable (SigningProgress) -> Void

    private var profiles: [ProvisioningProfile] { [request.profile] + request.additionalProfiles }

    func run() throws -> SigningResult {
        try step(.preparing, 0)
        let reader = try ZipReader(url: request.ipa)
        let inspection = try IPAInspector.inspect(reader, url: request.ipa)
        let issues = CompatibilityChecker.check(
            app: inspection, certificate: request.identity.summary, profile: request.profile,
            additionalProfiles: request.additionalProfiles, options: request.options, at: Date(),
            requiresAppleTrust: request.requiresAppleTrust
        )
        let errors = issues.filter { $0.severity == .error }.map(\.message)
        guard errors.isEmpty else { throw SigningError.incompatible(errors) }

        let markedExecutable = try IPAExtractor.extract(reader, to: folder) { try step(.extracting, $0) }
        let app = folder.appendingPathComponent(inspection.appFolder, isDirectory: true)

        try step(.modifying, 0)
        var options = request.options
        options.bundleIdentifier = options.identifier(for: inspection.metadata.bundleIdentifier, profile: request.profile)
        try AppBundleEditor.apply(options, to: app)
        try AppBundleEditor.editCode(options, adding: request.dylibs, substrate: request.substrate, in: app)

        let contents = try AppBundleContents(app: app)
        var removed: [String: [String]] = [:]
        var report = VerificationReport()
        if options.signs {
            removed = try sign(contents)
            try step(.verifying, 0)
            report = try SignatureVerifier(
                certificate: request.identity.certificate, teamIdentifier: request.profile.teamIdentifier, expectsProfiles: !options.removesProfile
            ).verify(app: app, profiles: profiles) { try step(.verifying, $0, $1) }
        }

        let archive = folder.appendingPathComponent("signed.ipa")
        try package(app: app, name: inspection.appFolder, contents: contents, markedExecutable: markedExecutable, to: archive)
        let metadata = try check(archive)
        try publish(archive)
        try step(.checking, 1)
        return SigningResult(output: request.output, metadata: metadata, verification: report, removedEntitlements: removed)
    }

    // MARK: Signing

    /// Signs from the inside out, because every signature seals the files below it.
    private func sign(_ contents: AppBundleContents) throws -> [String: [String]] {
        let total = Double(contents.looseBinaries.count + contents.bundles.count)
        var done = 0.0
        for binary in contents.looseBinaries {
            try step(.signing, done / total, binary.lastPathComponent)
            try sign(binary, identifier: nil, entitlements: Data(), infoPlist: Data(), codeResources: Data())
            done += 1
        }

        var removed: [String: [String]] = [:]
        for bundle in contents.bundles {
            try step(.signing, done / total, bundle.url.lastPathComponent)
            var entitlements = Data()
            if bundle.needsProfile {
                // Extensions without a profile of their own share the one of the app, which always gets the chosen one.
                let profile = bundle.path.isEmpty ? request.profile : ProfileSelector.profile(
                    for: bundle.identifier, selected: request.profile, others: request.additionalProfiles,
                    certificateFingerprint: request.identity.summary.fingerprint
                ) ?? request.profile
                let resolved = try EntitlementsResolver.resolve(
                    original: CodeSignature.entitlements(ofBinaryAt: bundle.executable), profile: profile,
                    bundleIdentifier: bundle.identifier, mode: request.options.entitlements
                )
                entitlements = resolved.xml
                if !resolved.removed.isEmpty { removed[bundle.identifier] = resolved.removed }
                if !request.options.removesProfile { try profile.data.write(to: bundle.url.appendingPathComponent("embedded.mobileprovision")) }
            }
            let resources = try CodeResources.build(for: bundle)
            let resourcesURL = bundle.url.appendingPathComponent(CodeResources.path)
            try FileManager.default.createDirectory(at: resourcesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try resources.write(to: resourcesURL)
            try sign(
                bundle.executable, identifier: bundle.identifier, entitlements: entitlements,
                infoPlist: Data(contentsOf: bundle.url.appendingPathComponent("Info.plist")), codeResources: resources
            )
            done += 1
        }
        return removed
    }

    private func sign(_ url: URL, identifier: String?, entitlements: Data, infoPlist: Data, codeResources: Data) throws {
        // The signing core follows offsets without checking them, so nothing reaches it unvalidated.
        let slices = try MachOFile(Data(contentsOf: url, options: .mappedIfSafe)).slices
        guard !slices.contains(where: \.isEncrypted) else { throw MachOError.encrypted }
        try Bridge.sign(
            url, identity: request.identity, team: request.profile.teamIdentifier, bundleIdentifier: identifier,
            entitlements: entitlements, infoPlist: infoPlist, codeResources: codeResources
        )
    }

    // MARK: Packaging

    private func package(app: URL, name: String, contents: AppBundleContents, markedExecutable: Set<String>, to archive: URL) throws {
        try step(.packaging, 0)
        let writer = try ZipWriter(url: archive, level: request.options.compression)
        let binaries = Set((contents.looseBinaries + contents.bundles.map(\.executable)).map(\.path))
        guard let enumerator = FileManager.default.enumerator(atPath: app.path) else { throw CocoaError(.fileReadUnknown) }
        var files: [String] = []
        var total: UInt64 = 0
        try writer.addDirectory("Payload")
        try writer.addDirectory(name)
        while let path = enumerator.nextObject() as? String {
            if enumerator.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                try writer.addDirectory("\(name)/\(path)")
            } else {
                files.append(path)
                total += (enumerator.fileAttributes?[.size] as? NSNumber)?.uint64Value ?? 0
            }
        }
        var done: UInt64 = 0
        for path in files {
            let url = app.appendingPathComponent(path)
            let archived = "\(name)/\(path)"
            try writer.addFile(archived, from: url, executable: binaries.contains(url.path) || markedExecutable.contains(archived)) { count in
                done += UInt64(count)
                try step(.packaging, Double(done) / Double(max(total, 1)))
            }
        }
        try writer.finish()
    }

    /// Reads the finished archive back, so a full disk or a write error can't go unnoticed.
    private func check(_ archive: URL) throws -> AppMetadata {
        let reader = try ZipReader(url: archive)
        let total = reader.entries.reduce(UInt64(0)) { $0 + $1.uncompressedSize }
        var done: UInt64 = 0
        for entry in reader.entries where !entry.isDirectory {
            try reader.read(entry) { chunk in
                done += UInt64(chunk.count)
                try step(.checking, Double(done) / Double(max(total, 1)))
                return true
            }
        }
        return try IPAInspector.inspect(reader, url: archive).metadata
    }

    private func publish(_ archive: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: request.output.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Fails when the output exists, so neither the original nor an earlier result can be overwritten.
        try files.moveItem(at: archive, to: request.output)
    }

    // MARK: Progress

    private func step(_ phase: SigningProgress.Phase, _ fraction: Double, _ detail: String? = nil) throws {
        try Task.checkCancellation()
        let (start, length) = phase.span
        report(SigningProgress(phase: phase, fraction: start + length * min(max(fraction, 0), 1), detail: detail))
    }
}

private extension SigningProgress.Phase {
    /// Start and length of each phase on the overall 0 to 1 scale.
    var span: (Double, Double) {
        switch self {
        case .preparing: (0, 0.02)
        case .extracting: (0.02, 0.23)
        case .modifying: (0.25, 0.05)
        case .signing: (0.30, 0.30)
        case .verifying: (0.60, 0.15)
        case .packaging: (0.75, 0.20)
        case .checking: (0.95, 0.05)
        }
    }
}
