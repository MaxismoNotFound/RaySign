import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct CertificatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let strays = model.profiles.profiles.filter { !model.hasCertificate($0) }
        Group {
            if model.certificates.records.isEmpty, strays.isEmpty {
                ContentUnavailableView {
                    Label("No certificates", systemImage: "person.badge.key").bouncesOnAppear()
                } description: {
                    Text("Import the .p12 file with your signing certificate and private key, and its provisioning profile.")
                } actions: {
                    Button("Import certificate", action: startImport).primaryActionStyle()
                }
            } else {
                List {
                    Group {
                        ForEach(model.certificates.records) { record in
                            NavigationLink { CertificateDetailView(id: record.id) } label: { CertificateRow(record: record) }
                        }
                        if !strays.isEmpty {
                            Section {
                                ForEach(strays) { profile in
                                    NavigationLink(profile.name) { ProfileDetailView(profile: profile) }
                                }
                            } header: { Text("Profiles without a certificate") } footer: {
                                Text("Import the certificate that one of these profiles includes, and the profile moves to it.")
                            }
                        }
                    }
                    .blurredRows()
                }
            }
        }
        .blurredScreen()
        .animates(model.certificates.records.map(\.id))
        .navigationTitle("Certificates")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Import certificate", systemImage: "plus", action: startImport) }
        }
    }

    private func startImport() { model.pendingCertificate = PendingCertificate() }
}

/// A certificate together with the profiles that include it.
private struct CertificateRow: View {
    @Environment(AppModel.self) private var model
    let record: CertificateRecord

    var body: some View {
        let profiles = model.profiles.profiles(containing: record.summary.fingerprint)
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text(record.name).font(.body.weight(.medium))
            if record.nickname != nil { Text(record.summary.commonName).font(.caption).foregroundStyle(.secondary) }
            HStack {
                CertificateStatusLabel(summary: record.summary)
                Text("until \(record.summary.validUntil, style: .date)").foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Group {
                if profiles.isEmpty {
                    Label("No provisioning profile", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ForEach(profiles) { Label($0.name, systemImage: "doc.badge.gearshape").foregroundStyle($0.isExpired() ? .red : .secondary) }
            }
            .font(.subheadline)
        }
    }
}

struct ImportCertificateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var p12: PickedFile?
    @State private var profile: PickedFile?
    @State private var picksP12 = false
    @State private var picksProfile = false
    @State private var nickname = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var attempts = 0
    @FocusState private var isFocused: Bool

    init(_ pending: PendingCertificate) { _p12 = State(initialValue: pending.file) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Button { picksP12 = true } label: { LabeledContent("Certificate", value: p12?.fileName ?? "Choose .p12") }
                            .filePicker(isPresented: $picksP12, types: [.pkcs12]) { read($0, into: $p12); isFocused = p12 != nil }
                        Button { picksProfile = true } label: { LabeledContent("Provisioning profile", value: profile?.fileName ?? "Choose .mobileprovision") }
                            .filePicker(isPresented: $picksProfile, types: [.mobileProvision, .mobileProvisioning]) { read($0, into: $profile) }
                    } footer: {
                        Text("You can also add the profile later.")
                    }
                    Section {
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .focused($isFocused)
                            .submitLabel(.done)
                            .onSubmit(add)
                    } footer: {
                        if let problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        } else {
                            Text("The password you chose when exporting the certificate. Leave it empty if there is none.")
                        }
                    }
                    Section("Nickname") { TextField("Optional", text: $nickname).accessibilityLabel("Nickname") }
                }
                .blurredRows()
            }
            .blurredScreen()
            .animates(problem)
            .navigationTitle("Import certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Import", action: add).disabled(p12 == nil) }
            }
            .onAppear { isFocused = p12 != nil }
        }
        .sensoryFeedback(.error, trigger: attempts)
        .presentationDetents([.large])
        .blurredSheet()
    }

    private func read(_ urls: [URL], into file: Binding<PickedFile?>) {
        guard let url = urls.first else { return }
        problem = nil
        do { file.wrappedValue = try model.pickedFile(url) } catch { fail(error) }
    }

    private func add() {
        guard let p12 else { return }
        do {
            try model.addCertificate(p12: p12.data, password: password, nickname: nickname, profile: profile?.data)
            password = ""
            dismiss()
        } catch { fail(error) }
    }

    private func fail(_ error: any Error) {
        problem = error.localizedDescription
        attempts += 1
    }
}

struct CertificateDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var nickname = ""
    @State private var picksProfiles = false
    @State private var isChecking = false
    @State private var revocation: RevocationStatus?

    var body: some View {
        if let record = model.certificates.records.first(where: { $0.id == id }) {
            details(record)
                .navigationTitle(record.name)
                .navigationBarTitleDisplayMode(.inline)
                .onAppear { nickname = record.nickname ?? "" }
                .onDisappear(perform: rename)
                .filePicker(isPresented: $picksProfiles, types: [.mobileProvision, .mobileProvisioning], allowsMultipleSelection: true) {
                    model.importProfiles($0, for: record)
                }
        } else {
            ContentUnavailableView("This certificate was removed", systemImage: "person.badge.key")
        }
    }

    private func details(_ record: CertificateRecord) -> some View {
        let summary = record.summary
        return List {
            Group {
                Section("Nickname") {
                    TextField(summary.commonName, text: $nickname).submitLabel(.done).onSubmit(rename).accessibilityLabel("Nickname")
                }
                Section("Certificate") {
                    CertificateStatusLabel(summary: summary).font(.headline)
                    LabeledContent("Valid from") { Text(summary.validFrom, style: .date) }
                    LabeledContent("Expires") { Text(summary.validUntil, style: .date) }
                }
                Section("Provisioning profile") {
                    ForEach(model.profiles.profiles(containing: summary.fingerprint)) { profile in
                        NavigationLink { ProfileDetailView(profile: profile) } label: {
                            VStack(alignment: .leading, spacing: Space.tiny) {
                                Text(profile.name)
                                Text(profile.bundleIdentifierPattern).font(.subheadline).foregroundStyle(.secondary)
                                ProfileStatus(profile: profile).font(.subheadline)
                            }
                        }
                    }
                    Button("Add profile", systemImage: "plus") { picksProfiles = true }
                }
                Section("Details") {
                    Fact("Name", summary.commonName)
                    Fact("Organization", summary.organization)
                    Fact("Team ID", summary.teamIdentifier)
                    Fact("Issued by", summary.issuer)
                    LabeledContent("Issued by Apple", value: summary.isAppleIssued ? "Yes" : "No")
                    Fact("Serial number", summary.serialNumber)
                    Fact("SHA-256", summary.fingerprint)
                }
                Section {
                    Button("Check with Apple", systemImage: "checkmark.shield", action: check).disabled(isChecking)
                    if isChecking { ProgressView() }
                    if let revocation { result(revocation).bouncesOnAppear() }
                } header: { Text("Revocation") } footer: {
                    Text("Asks Apple's servers whether the certificate was revoked. Only its serial number and issuer are sent.")
                }
                Section {
                    DeleteButton(title: "Remove certificate", message: "The private key and the provisioning profiles for this certificate are deleted from this device. Apps you already signed aren't affected.") {
                        do { try model.removeCertificate(record); dismiss() } catch { model.report("The certificate couldn't be removed", error) }
                    }
                }
            }
            .blurredRows()
        }
        .blurredScreen()
    }

    private func rename() {
        do { try model.certificates.rename(id, to: nickname) } catch { model.report("The nickname couldn't be saved", error) }
    }

    private func check() {
        isChecking = true
        Task {
            defer { isChecking = false }
            do {
                revocation = await RevocationChecker.check(try model.certificates.identity(for: id).certificate)
            } catch { model.report("The certificate couldn't be checked", error) }
        }
    }

    @ViewBuilder private func result(_ status: RevocationStatus) -> some View {
        switch status {
        case .notRevoked: Label("Not revoked", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .revoked: Label("Revoked by Apple. Apps signed with it won't open.", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        case .unknown(let reason): Label("No clear answer. \(reason)", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }
}
