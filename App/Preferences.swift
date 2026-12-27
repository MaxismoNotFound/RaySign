import LocalAuthentication
import RaySignKit
import SwiftUI

enum Preference {
    static let appearance = "appearance"
    static let accent = "accent"
    static let showsDescriptions = "showsDescriptions"
    static let requiresAuthentication = "requiresAuthentication"
    static let refreshesOnLaunch = "refreshesOnLaunch"
    static let tabOrder = "tabOrder"
    static let cleanup = "cleanup"
    static let ppqProtection = "ppqProtection"
    static let installsAfterSigning = "installsAfterSigning"
    private static let signingOptions = "signingOptions"
    private static let ppqSuffix = "ppqSuffix"

    static var activeCleanup: Cleanup { UserDefaults.standard.string(forKey: cleanup).flatMap(Cleanup.init) ?? .nothing }

    /// The options that an app starts with when it is signed for the first time.
    static var signingDefaults: SigningOptions {
        get { UserDefaults.standard.data(forKey: signingOptions).flatMap { try? JSONDecoder().decode(SigningOptions.self, from: $0) } ?? SigningOptions() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: signingOptions) }
    }

    /// Nil when PPQ Protection is off. It never changes, so signing an app again replaces the installed one.
    static var activePPQSuffix: String? {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: ppqProtection) else { return nil }
        if let saved = defaults.string(forKey: ppqSuffix) { return saved }
        let new = String((0..<6).compactMap { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement() })
        defaults.set(new, forKey: ppqSuffix)
        return new
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum DeviceOwner {
    /// Asks for Face ID, Touch ID or the passcode. Throws when the user cancels or the device has no passcode.
    static func authenticate(_ reason: String) async throws {
        do {
            try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            throw CancellationError()
        }
    }
}
