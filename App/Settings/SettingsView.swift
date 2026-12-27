import LocalAuthentication
import RaySignKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.refreshesOnLaunch) private var refreshesOnLaunch = true
    @AppStorage(Preference.ppqProtection) private var ppqProtection = false
    @AppStorage(Preference.requiresAuthentication) private var requiresAuthentication = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        NavigationLink { AppearanceView() } label: { Label("Appearance", systemImage: "paintbrush") }
                    }
                    Section("Signing") {
                        NavigationLink { CertificatesView() } label: {
                            LabeledContent { Text(model.certificates.records.count, format: .number) } label: { Label("Certificates", systemImage: "person.badge.key") }
                        }
                        NavigationLink { SigningDefaultsView() } label: { Label("Signing options", systemImage: "slider.horizontal.3") }
                    }
                    Section {
                        Toggle(isOn: $ppqProtection) { Label("PPQ Protection", systemImage: "shield.lefthalf.filled") }
                    } footer: {
                        Text("For free Apple Accounts; paid certificates ignore this setting. Some profiles make iOS ask Apple about each app, and signing a known app's identifier can get the account flagged. With this on, such apps get a random ending on their identifier. An app that is already installed then installs a second time, with its own data.")
                    }
                    Section {
                        // A value, because the links on that page are values too: after a link with a view, SwiftUI opens the page twice.
                        NavigationLink(value: SourceRoute.list) {
                            LabeledContent { Text(model.sources.sources.count, format: .number) } label: { Label("Sources", systemImage: "square.stack.3d.up") }
                        }
                        Toggle(isOn: $refreshesOnLaunch) { Label("Refresh sources when RaySign opens", systemImage: "arrow.clockwise") }
                    } header: { Text("Sources") } footer: { Text("Also looks for a new version of RaySign. Only catalogs are refreshed: apps are never downloaded or updated automatically.") }
                    Section {
                        Toggle(isOn: Binding(get: { requiresAuthentication }, set: setAuthentication)) {
                            Label("Require \(Self.biometryName) to sign", systemImage: "lock.shield")
                        }
                    } header: { Text("Security") } footer: {
                        Text("Certificates and passwords are kept in the Keychain on this device only. They are never uploaded, synced or included in backups.")
                    }
                    Section {
                        NavigationLink { AboutView() } label: { Label("About RaySign", systemImage: "info.circle") }
                    }
                }
                .blurredRows()
            }
            .blurredScreen()
            .navigationTitle("Settings")
            .sourceDestinations()
        }
        .zoomScope()
    }

    /// Both directions need the device owner, so nobody else can switch the protection off.
    private func setAuthentication(_ isOn: Bool) {
        Task {
            do {
                try await DeviceOwner.authenticate(isOn ? "Protect signing" : "Stop protecting signing")
                requiresAuthentication = isOn
            } catch { model.report("The setting wasn't changed", error) }
        }
    }

    private static let biometryName: String = {
        let context = LAContext()
        // The type is only known after asking whether a policy can be evaluated.
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "the passcode"
        }
    }()
}
