import LocalAuthentication
import RaySignKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.appearance) private var appearance = Appearance.system
    @AppStorage(Preference.refreshesOnLaunch) private var refreshesOnLaunch = true
    @AppStorage(Preference.requiresAuthentication) private var requiresAuthentication = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Signing identities") {
                    NavigationLink { CertificatesView() } label: {
                        LabeledContent { Text(model.certificates.records.count, format: .number) } label: { Label("Certificates", systemImage: "person.badge.key") }
                    }
                    NavigationLink { ProfilesView() } label: {
                        LabeledContent { Text(model.profiles.profiles.count, format: .number) } label: { Label("Provisioning profiles", systemImage: "doc.badge.gearshape") }
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { requiresAuthentication }, set: setAuthentication)) {
                        Label("Require \(Self.biometryName) to sign", systemImage: "lock.shield")
                    }
                } header: { Text("Security") } footer: {
                    Text("Certificates and passwords are kept in the Keychain on this device only. They are never uploaded, synced or included in backups.")
                }
                Section {
                    NavigationLink { TrustView().navigationTitle("Installing apps").navigationBarTitleDisplayMode(.inline) } label: {
                        Label("Installing apps", systemImage: "square.and.arrow.down")
                    }
                }
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) { ForEach(Appearance.allCases) { Text($0.title) } }.pickerStyle(.segmented)
                }
                Section {
                    Toggle(isOn: $refreshesOnLaunch) { Label("Refresh sources when RaySign opens", systemImage: "arrow.clockwise") }
                } header: { Text("Sources") } footer: { Text("Only catalogs are refreshed. Apps are never downloaded or updated automatically.") }
                Section {
                    NavigationLink { AboutView() } label: { Label("About RaySign", systemImage: "info.circle") }
                }
            }
            .navigationTitle("Settings")
        }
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
