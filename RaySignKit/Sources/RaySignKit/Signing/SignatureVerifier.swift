import Foundation

/// Checks a signed app from scratch. It shares no code with the signing core: hashes come from
/// CryptoKit and structures from RaySign's own parsers, so a bug in one is caught by the other.
struct SignatureVerifier {
    let certificate: Data
    let teamIdentifier: String
    /// Whether apps and extensions must contain their profile, or must not.
    var expectsProfiles = true

    func verify(app: URL, profiles: [ProvisioningProfile], progress: (Double, String) throws -> Void = { _, _ in }) throws -> VerificationReport {
        let contents = try AppBundleContents(app: app)
        var report = VerificationReport()
        let total = Double(contents.bundles.count + 1)

        for binary in contents.looseBinaries {
            _ = try verifyBinary(binary, identifier: nil, infoPlist: nil, codeResources: nil)
            report.binaries += 1
        }
        for (index, bundle) in contents.bundles.enumerated() {
            try progress(Double(index + 1) / total, bundle.url.lastPathComponent)
            let resources = try Data(contentsOf: bundle.url.appendingPathComponent(CodeResources.path))
            let info = try Data(contentsOf: bundle.url.appendingPathComponent("Info.plist"))
            let entitlements = try verifyBinary(bundle.executable, identifier: bundle.identifier, infoPlist: info, codeResources: resources)
            report.sealedFiles += try CodeResources.verify(resources, for: bundle)
            if bundle.needsProfile { try verifyProfile(of: bundle, entitlements: entitlements, profiles: profiles) }
            report.binaries += 1
            report.bundles += 1
        }
        return report
    }

    private func fail(_ file: URL, _ reason: String) -> SigningError {
        .verificationFailed("\(file.lastPathComponent): \(reason)")
    }

    private func verifyProfile(of bundle: CodeBundle, entitlements: PropertyList, profiles: [ProvisioningProfile]) throws {
        let file = bundle.url.appendingPathComponent("embedded.mobileprovision")
        guard expectsProfiles else {
            guard !FileManager.default.fileExists(atPath: file.path) else { throw fail(bundle.url, "it still contains a profile.") }
            // Nothing in the app tells which profile it was, so one that fits has to be among them.
            guard profiles.contains(where: { (try? check(bundle, entitlements, against: $0)) != nil }) else {
                throw fail(bundle.url, "no profile fits its signature.")
            }
            return
        }
        let data = try Data(contentsOf: file)
        guard let profile = profiles.first(where: { $0.data == data }) else { throw fail(bundle.url, "the embedded profile is wrong.") }
        try check(bundle, entitlements, against: profile)
    }

    private func check(_ bundle: CodeBundle, _ entitlements: PropertyList, against profile: ProvisioningProfile) throws {
        guard profile.contains(certificateFingerprint: certificate.sha256Hex) else {
            throw fail(bundle.url, "the profile doesn't include the signing certificate.")
        }
        // The bundle's own identifier may differ from the one that the profile permits, but the signature has to claim that one.
        guard entitlements["application-identifier"] as? String
                == "\(profile.applicationIdentifierPrefix).\(profile.permittedIdentifier(for: bundle.identifier))"
        else { throw fail(bundle.url, "the application identifier doesn't match the profile.") }
        guard EntitlementsResolver.isAllowed(entitlements, by: profile) else {
            throw fail(bundle.url, "it claims entitlements the profile doesn't grant.")
        }
    }

    /// Verifies every architecture and returns the entitlements of the last one.
    private func verifyBinary(_ url: URL, identifier: String?, infoPlist: Data?, codeResources: Data?) throws -> PropertyList {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var entitlements: PropertyList = [:]
        for slice in try MachOFile(data).slices {
            guard let range = slice.signature else { throw fail(url, "it has no signature.") }
            let start = data.startIndex + slice.offset
            let code = data[start..<(start + slice.size)]
            let signature = try CodeSignature(data.subdata(in: (start + range.lowerBound)..<(start + range.upperBound)))

            guard signature.directories.contains(where: { $0.hashType == 2 }) else { throw fail(url, "it has no SHA-256 signature.") }
            for directory in signature.directories {
                // The signature must start exactly where the hashed code ends, or some bytes go unchecked.
                guard directory.codeLimit == range.lowerBound, directory.matches(slice: code) else {
                    throw fail(url, "its code doesn't match the signature.")
                }
                guard directory.teamIdentifier == teamIdentifier else { throw fail(url, "the team identifier is wrong.") }
                if let identifier, directory.identifier != identifier { throw fail(url, "the bundle identifier is wrong.") }
                let sealed: [(Int, Data?)] = [
                    (2, signature.blob(2)), (5, signature.blob(5)), (7, signature.blob(7))
                ] + (infoPlist == nil ? [] : [(1, infoPlist), (3, codeResources)])
                for (slot, content) in sealed {
                    guard directory.specialSlot(slot) == content.map(directory.hash) else {
                        throw fail(url, "part \(slot) of the signature doesn't match.")
                    }
                }
            }
            try verifyCMS(signature, file: url)
            if let xml = signature.entitlements { entitlements = try PropertyListFile.decode(xml).0 }
        }
        return entitlements
    }

    private func verifyCMS(_ signature: CodeSignature, file: URL) throws {
        guard let cms = signature.cms, let primary = signature.blob(0),
              let message = Bridge.verifyCMS(cms, detached: primary) else {
            throw fail(file, "the cryptographic signature is invalid.")
        }
        guard message.signer == certificate else { throw fail(file, "it was signed by a different certificate.") }
        // The message covers the first directory directly and the others through this list of hashes.
        guard let attribute = Bridge.signedAttribute("1.2.840.113635.100.9.1", of: cms),
              let hashes = try? PropertyListFile.decode(attribute).0["cdhashes"] as? [Data],
              hashes == signature.directories.map({ $0.hash($0.blob).prefix(20) }).map({ Data($0) })
        else { throw fail(file, "the signed directory list doesn't match.") }
    }
}
