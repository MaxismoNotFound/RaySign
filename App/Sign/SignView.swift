import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct SignView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.requiresAuthentication) private var requiresAuthentication = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let session = model.signing
        NavigationStack {
            Group {
                switch session.state {
                case .editing: form
                case .running(let progress): SigningProgressView(progress: progress) { session.cancel() }
                case .finished(let record): SigningResultView(record: record)
                case .failed(let reason): SigningFailureView(reason: reason)
                }
            }
            .blurredScreen()
            .transition(.blurReplace)
            .animates(phase)
            .navigationTitle("Sign")
            .toolbar {
                // A running signing has Cancel, and a finished one has Done.
                if phase == .editing || phase == .failed { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(session.isRunning)
        .prompts()
        .blurredSheet()
        .sensoryFeedback(trigger: phase) { _, phase in
            switch phase {
            case .finished: .success
            case .failed: .error
            default: nil
            }
        }
    }

    private enum Phase { case editing, running, finished, failed }
    private var phase: Phase {
        switch model.signing.state {
        case .editing: .editing
        case .running: .running
        case .finished: .finished
        case .failed: .failed
        }
    }

    private var form: some View {
        List {
            Group {
                Section("App") { appRow }
                if let app = model.signing.app {
                    Section("Identity") { CertificatePicker(); ProfilePicker() }
                    Section {
                        NavigationLink { SigningOptionsView(app: app) } label: {
                            LabeledContent("Options") { Text(model.signing.options == Preference.signingDefaults ? "Default" : "Customized") }
                        }
                    }
                    compatibility
                }
            }
            .blurredRows()
        }
        .animates(model.signing.issues)
        .floatingBar {
            if model.signing.app != nil {
                Button {
                    model.signing.start(requiresAuthentication: requiresAuthentication)
                } label: {
                    Label(model.signing.options.signs ? "Sign app" : "Modify app", systemImage: "signature").frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
                .controlSize(.large)
                .disabled(!model.signing.canSign)
                .accessibilityIdentifier("sign-app")
            }
        }
    }

    @ViewBuilder private var appRow: some View {
        if let app = model.signing.app {
            AppRow(icon: model.library.icon(for: app), title: app.metadata.name) {
                Text(app.metadata.versionText)
                Text(app.metadata.bundleIdentifier).lineLimit(1).truncationMode(.middle)
            }
            if model.library.ipa(for: app) == nil {
                Label("The IPA was removed from this device. Import it again to sign.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } else {
            Text("Choose an app in the library first.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var compatibility: some View {
        if model.signing.certificate != nil, model.signing.profile != nil {
            Section("Compatibility") {
                let issues = model.signing.issues
                if !issues.contains(where: { $0.severity == .error }) {
                    Label(model.signing.options.signs ? "Ready to sign" : "Ready to modify", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                ForEach(issues) { IssueRow(issue: $0) }
            }
        }
    }
}

private struct CertificatePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.signing
        if model.certificates.records.isEmpty {
            NavigationLink { CertificatesView() } label: { Label("Import a certificate", systemImage: "person.badge.key") }
        } else {
            Picker("Certificate", selection: $session.certificateID) {
                Text("None").tag(UUID?.none)
                ForEach(model.certificates.records) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.navigationLink)
            .scrollContentBackground(.visible)
        }
    }
}

private struct ProfilePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.signing
        if model.profiles.profiles.isEmpty {
            NavigationLink { CertificatesView() } label: { Label("Import a provisioning profile", systemImage: "doc.badge.plus") }
        } else {
            Picker("Profile", selection: $session.profileID) {
                Text("None").tag(String?.none)
                ForEach(model.profiles.profiles) { profile in
                    VStack(alignment: .leading) {
                        Text(profile.name)
                        Text(profile.isExpired() ? "Expired" : profile.bundleIdentifierPattern).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(Optional(profile.id))
                }
            }
            .pickerStyle(.navigationLink)
            .scrollContentBackground(.visible)
        }
    }
}

extension UTType {
    static let ipa = UTType(importedAs: "com.apple.itunes.ipa", conformingTo: .data)
    static let dylib = UTType(filenameExtension: "dylib", conformingTo: .data) ?? .data
    static let mobileProvision = UTType(importedAs: "com.apple.mobileprovision", conformingTo: .data)
    static let mobileProvisioning = UTType(importedAs: "app.raysign.mobileprovisioning", conformingTo: .data)
}
