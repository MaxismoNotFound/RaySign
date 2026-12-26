import LocalAuthentication
import SwiftUI

enum Preference {
    static let appearance = "appearance"
    static let requiresAuthentication = "requiresAuthentication"
    static let refreshesOnLaunch = "refreshesOnLaunch"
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
