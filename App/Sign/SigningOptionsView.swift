import RaySignKit
import SwiftUI

/// The options for the app that is being signed.
struct SigningOptionsView: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    @State private var picksDylibs = false

    var body: some View {
        @Bindable var session = model.signing
        Form {
            Group {
                Section {
                    OptionField("Name", app.metadata.name, $session.options.displayName)
                    OptionField("Bundle identifier", identifier, $session.options.bundleIdentifier, keyboard: .URL)
                    OptionField("Version", app.metadata.version, $session.options.version, keyboard: .decimalPad)
                    OptionField("Minimum iOS", app.metadata.minimumOSVersion, $session.options.minimumOSVersion, keyboard: .decimalPad)
                } header: {
                    Text("App information")
                } footer: {
                    if session.options.problems.isEmpty {
                        Text("Empty fields keep the app's own values, and the bundle identifier changes only if the profile or PPQ Protection requires it. Lowering the minimum iOS version doesn't make an app work on older systems.")
                    } else {
                        Text(session.options.problems.joined(separator: "\n")).foregroundStyle(.red)
                    }
                }
                Section {
                    ForEach(model.dylibs.names, id: \.self) { name in
                        Toggle(name, isOn: Binding { session.options.dylibs?.contains(name) == true } set: { session.setDylib(name, isUsed: $0) })
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { model.removeDylib(name) } }
                    }
                    Button("Import dylibs", systemImage: "plus") { picksDylibs = true }
                } header: {
                    Text("Dylibs")
                } footer: {
                    Text("The app loads the ones that are on when it starts. Add only dylibs you trust: they can do everything the app can. Without a jailbreak, tweaks that patch C functions may not work.")
                }
                OptionSections(options: $session.options, app: app)
                Section { Button("Reset to defaults") { session.options = Preference.signingDefaults }.disabled(session.options == Preference.signingDefaults) }
            }
            .blurredRows()
        }
        .blurredScreen()
        .navigationTitle("Options")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .filePicker(isPresented: $picksDylibs, types: [.dylib], allowsMultipleSelection: true) { model.importDylibs($0) }
    }

    private var identifier: String {
        let original = app.metadata.bundleIdentifier
        return model.signing.profile.map { model.signing.activeOptions.identifier(for: original, profile: $0) } ?? original
    }
}

/// The options that apps start with, and what happens after signing.
struct SigningDefaultsView: View {
    @State private var options = Preference.signingDefaults
    @AppStorage(Preference.installsAfterSigning) private var installsAfterSigning = false
    @AppStorage(Preference.cleanup) private var cleanup = Cleanup.nothing

    var body: some View {
        Form {
            Group {
                Section {
                    OptionField("Minimum iOS", "App's own", $options.minimumOSVersion, keyboard: .decimalPad)
                } footer: {
                    if options.problems.isEmpty {
                        Text("Every app starts with the options on this page, and you can change them for each one before signing. Signing an app again uses the options from its last time.")
                    } else {
                        Text(options.problems.joined(separator: "\n")).foregroundStyle(.red)
                    }
                }
                OptionSections(options: $options, app: nil)
                Section {
                    Toggle(isOn: $installsAfterSigning) { Label("Install after signing", systemImage: "arrow.down.circle") }
                    Picker(selection: $cleanup) { ForEach(Cleanup.allCases, id: \.self) { Text($0.title) } } label: {
                        Label("Delete after signing", systemImage: "trash")
                    }
                } header: { Text("After signing") } footer: { Text(cleanup.explanation) }
                Section { Button("Reset to defaults") { options = SigningOptions() }.disabled(options == SigningOptions()) }
            }
            .blurredRows()
        }
        .blurredScreen()
        .navigationTitle("Signing options")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: options) { Preference.signingDefaults = options }
    }
}

/// The options that make sense for one app as well as for all of them.
private struct OptionSections: View {
    @Binding var options: SigningOptions
    /// Nil for all apps.
    let app: LibraryApp?

    var body: some View {
        Section {
            Picker(selection: $options.signs) {
                Text("Sign").tag(true)
                Text("Modify only").tag(false)
            } label: { Label("Signing type", systemImage: "signature") }
            Picker(selection: $options.entitlements) {
                Text("Match the app").tag(EntitlementsMode.matchApp)
                Text("Everything in the profile").tag(EntitlementsMode.fullProfile)
            } label: { Label("Entitlements", systemImage: "checklist") }
            Picker(selection: $options.compression) {
                Text("None").tag(CompressionLevel.none)
                Text("Fast").tag(CompressionLevel.fast)
                Text("Balanced").tag(CompressionLevel.balanced)
                Text("Smallest file").tag(CompressionLevel.smallest)
            } label: { Label("Compression", systemImage: "archivebox") }
        } header: {
            Text("Signing")
        } footer: {
            Text("Modify only applies the options and exports an IPA that another tool has to sign. Matching the app keeps only the entitlements it was built with and the profile allows.")
        }
        Section {
            Picker(selection: $options.injectionPath) { ForEach(SigningOptions.InjectionPath.allCases, id: \.self) { Text($0.rawValue) } } label: {
                Label("Injection path", systemImage: "doc.badge.gearshape")
            }
            Picker(selection: $options.injectionFolder) { ForEach(SigningOptions.InjectionFolder.allCases, id: \.self) { Text($0.rawValue) } } label: {
                Label("Injection folder", systemImage: "folder.badge.gearshape")
            }
            Toggle(isOn: $options.injectsIntoExtensions) { Label("Inject into extensions", systemImage: "syringe") }
        } header: {
            Text("Modifications")
        } footer: {
            Text("Where the dylibs you add go, and how the app finds them.")
        }
        Section {
            Toggle(isOn: $options.enablesFileSharing) { Label("File sharing", systemImage: "folder.badge.person.crop") }
            Toggle(isOn: $options.enablesITunesSharing) { Label("iTunes file sharing", systemImage: "music.note.list") }
            Toggle(isOn: $options.enablesProMotion) { Label("ProMotion", systemImage: "gauge.with.dots.needle.67percent") }
            Toggle(isOn: $options.enablesGameMode) { Label("Game Mode", systemImage: "gamecontroller") }
            Toggle(isOn: $options.requiresFullScreen) { Label("Full screen on iPad", systemImage: "ipad.landscape") }
        } header: {
            Text("App features")
        } footer: {
            Text("File sharing shows the app's documents in Files. iTunes file sharing shows them only on a connected computer.")
        }
        Section {
            Toggle(isOn: $options.removesExtensions) { Label("Remove app extensions", systemImage: "puzzlepiece.extension") }
                .disabled(lacks(.appExtension))
            Toggle(isOn: $options.removesWatchApp) { Label("Remove Apple Watch app", systemImage: "applewatch") }
                .disabled(lacks(.watchApp))
            Toggle(isOn: $options.removesDeviceRestrictions) { Label("Remove device model limits", systemImage: "iphone") }
            Toggle(isOn: $options.removesURLSchemes) { Label("Remove URL schemes", systemImage: "ellipsis.curlybraces") }
            Toggle(isOn: $options.removesProfile) { Label("Remove provisioning", systemImage: "doc.badge.gearshape") }
        } header: {
            Text("Removal")
        } footer: {
            Text("Without URL schemes, links and sign-in pages can't return to the app. Removing the provisioning leaves the .mobileprovision file out, which some apps look for to find out that they were signed again. iOS may then refuse the app, unless this device already has the profile.")
        }
        Section {
            Toggle(isOn: $options.renamesLocalizations) { Label("Force localization", systemImage: "character.bubble") }
        } footer: {
            Text("A name you enter also replaces the names that the app has in other languages. When off, iOS keeps showing those.")
        }
        Section {
            Toggle(isOn: $options.replacesSubstrate) { Label("Replace Substrate with ElleKit", systemImage: "pencil") }
            Toggle(isOn: $options.enablesLiquidGlass) { Label("Enable Liquid Glass", systemImage: "26.circle") }
        } header: {
            Text("Experiments")
        } footer: {
            Text("Tweaks made for CydiaSubstrate need ElleKit on current iOS versions. Liquid Glass makes iOS 26 and later give the app the new design. It doesn't work with every app, and some may look wrong or close.")
        }
    }

    private func lacks(_ kind: NestedBundle.Kind) -> Bool { app.map { !$0.nested.contains { $0.kind == kind } } ?? false }
}

/// A text field that is nil when it's empty.
private struct OptionField: View {
    let title: LocalizedStringKey
    let current: String?
    @Binding var value: String?
    let keyboard: UIKeyboardType

    init(_ title: LocalizedStringKey, _ current: String?, _ value: Binding<String?>, keyboard: UIKeyboardType = .default) {
        self.title = title
        self.current = current
        _value = value
        self.keyboard = keyboard
    }

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { value ?? "" }, set: { value = $0.isEmpty ? nil : $0 }), prompt: Text(current ?? ""))
                .multilineTextAlignment(.trailing)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(keyboard == .default ? .words : .never)
        }
    }
}

private extension Cleanup {
    var title: LocalizedStringKey {
        switch self {
        case .nothing: "Keep all files"
        case .original: "Delete the original IPA"
        case .files: "Delete all files, keep the record"
        case .everything: "Remove from library"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .nothing: "The original and the signed IPA both stay in the library."
        case .original: "The signed IPA stays, so you can install the app again. To sign it again, import it again."
        case .files: "The original goes after signing, the signed IPA once iOS has stopped working on the installation. RaySign can't see whether it succeeded. The library keeps the app, its signing history and its updates."
        case .everything: "The original goes after signing. The signed IPA and the library entry follow once iOS has stopped working on the installation. RaySign can't see whether it succeeded, and no longer lists updates for the app."
        }
    }
}
