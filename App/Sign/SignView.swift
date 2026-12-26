import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct SignView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.requiresAuthentication) private var requiresAuthentication = false
    @State private var picksFile = false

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
            .navigationTitle("Sign")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Library", systemImage: "books.vertical") { model.showsLibrary = true }
                }
            }
            .fileImporter(isPresented: $picksFile, allowedContentTypes: [.ipa]) { result in
                switch result {
                case .success(let url): Task { await model.importIPA(url) }
                case .failure(let error): model.report("The app couldn't be opened", error)
                }
            }
        }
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
            Section("App") { appRow }
            if let app = model.signing.app, !model.library.apps.isEmpty {
                Section("Identity") { CertificatePicker(); ProfilePicker() }
                Section {
                    NavigationLink { SigningOptionsView(app: app) } label: {
                        LabeledContent("Options") { Text(model.signing.options == SigningOptions() ? "Default" : "Customized") }
                    }
                }
                compatibility
            }
        }
        .floatingBar {
            if model.signing.app != nil {
                Button {
                    model.signing.start(requiresAuthentication: requiresAuthentication)
                } label: {
                    Label("Sign app", systemImage: "signature").frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
                .controlSize(.large)
                .disabled(!model.signing.canSign)
                .accessibilityIdentifier("sign-app")
            }
        }
    }

    @ViewBuilder private var appRow: some View {
        if model.isImporting {
            HStack(spacing: Space.medium) { ProgressView(); Text("Checking the app…") }
        } else if let app = model.signing.app {
            AppRow(icon: model.library.icon(for: app), title: app.metadata.name) {
                Text(app.metadata.versionText)
                Text(app.metadata.bundleIdentifier).lineLimit(1).truncationMode(.middle)
            }
            if model.library.ipa(for: app) == nil {
                Label("The IPA was removed from this device. Import it again to sign.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } else {
            Text("Choose an IPA from Files, or pick one you already have in the library.").foregroundStyle(.secondary)
        }
        Button(model.signing.app == nil ? "Choose an IPA" : "Choose another IPA", systemImage: "folder") { picksFile = true }
            .disabled(model.isImporting)
        if !model.library.apps.isEmpty {
            Button("Choose from library", systemImage: "books.vertical") { model.showsLibrary = true }
        }
    }

    @ViewBuilder private var compatibility: some View {
        if model.signing.certificate != nil, model.signing.profile != nil {
            Section("Compatibility") {
                let issues = model.signing.issues
                if !issues.contains(where: { $0.severity == .error }) {
                    Label("Ready to sign", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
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
                ForEach(model.certificates.records) { Text($0.summary.commonName).tag(Optional($0.id)) }
            }
            .pickerStyle(.navigationLink)
        }
    }
}

private struct ProfilePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.signing
        if model.profiles.profiles.isEmpty {
            NavigationLink { ProfilesView() } label: { Label("Import a provisioning profile", systemImage: "doc.badge.plus") }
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
        }
    }
}

extension UTType {
    static let ipa = UTType(importedAs: "com.apple.itunes.ipa", conformingTo: .data)
    static let mobileProvision = UTType(importedAs: "com.apple.mobileprovision", conformingTo: .data)
    static let mobileProvisioning = UTType(importedAs: "app.raysign.mobileprovisioning", conformingTo: .data)
}
