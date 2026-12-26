import RaySignKit
import SwiftUI

struct SigningOptionsView: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp

    var body: some View {
        @Bindable var session = model.signing
        Form {
            Section {
                field("Name", app.metadata.name, $session.options.displayName)
                field("Bundle identifier", app.metadata.bundleIdentifier, $session.options.bundleIdentifier, keyboard: .URL)
                field("Version", app.metadata.version, $session.options.version, keyboard: .decimalPad)
                field("Minimum iOS", app.metadata.minimumOSVersion, $session.options.minimumOSVersion, keyboard: .decimalPad)
            } header: {
                Text("App information")
            } footer: {
                if session.options.problems.isEmpty {
                    Text("Empty fields keep the app's own values. Lowering the minimum iOS version doesn't make an app work on older systems.")
                } else {
                    Text(session.options.problems.joined(separator: "\n")).foregroundStyle(.red)
                }
            }
            Section {
                Picker("Entitlements", selection: $session.options.entitlements) {
                    Text("Match the app").tag(EntitlementsMode.matchApp)
                    Text("Everything in the profile").tag(EntitlementsMode.fullProfile)
                }
            } footer: {
                Text("Matching the app keeps only what it was built with and the profile allows.")
            }
            Section("Contents") {
                Toggle("Remove app extensions", isOn: $session.options.removesExtensions)
                    .disabled(!app.nested.contains { $0.kind == .appExtension })
                Toggle("Remove Apple Watch app", isOn: $session.options.removesWatchApp)
                    .disabled(!app.nested.contains { $0.kind == .watchApp })
                Toggle("Remove device model limits", isOn: $session.options.removesDeviceRestrictions)
                Toggle("Show documents in Files", isOn: $session.options.enablesFileSharing)
            }
            Section {
                Picker("Compression", selection: $session.options.compression) {
                    Text("None").tag(CompressionLevel.none)
                    Text("Fast").tag(CompressionLevel.fast)
                    Text("Balanced").tag(CompressionLevel.balanced)
                    Text("Smallest file").tag(CompressionLevel.smallest)
                }
            }
            Section { Button("Reset to defaults") { session.options = SigningOptions() }.disabled(session.options == SigningOptions()) }
        }
        .navigationTitle("Options")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    private func field(_ title: LocalizedStringKey, _ current: String?, _ value: Binding<String?>, keyboard: UIKeyboardType = .default) -> some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 }), prompt: Text(current ?? ""))
                .multilineTextAlignment(.trailing)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(keyboard == .default ? .words : .never)
        }
    }
}
