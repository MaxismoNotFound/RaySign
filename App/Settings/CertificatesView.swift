import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct CertificatesView: View {
    @Environment(AppModel.self) private var model
    @State private var picksFile = false

    var body: some View {
        Group {
            if model.certificates.records.isEmpty {
                ContentUnavailableView {
                    Label("No certificates", systemImage: "person.badge.key")
                } description: {
                    Text("Import the .p12 file that contains your signing certificate and its private key.")
                } actions: {
                    Button("Import certificate") { picksFile = true }.primaryActionStyle()
                }
            } else {
                List(model.certificates.records) { record in
                    NavigationLink { CertificateDetailView(record: record) } label: {
                        VStack(alignment: .leading, spacing: Space.tiny) {
                            Text(record.summary.commonName).font(.body.weight(.medium))
                            HStack {
                                CertificateStatusLabel(summary: record.summary)
                                Text("until \(record.summary.validUntil, style: .date)").foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }
        }
        .navigationTitle("Certificates")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Import certificate", systemImage: "plus") { picksFile = true } }
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.pkcs12]) { result in
            switch result {
            case .success(let url): model.openCertificate(url)
            case .failure(let error): model.report("The certificate couldn't be opened", error)
            }
        }
    }
}

struct ImportCertificateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let file: PendingCertificate
    @State private var password = ""
    @State private var problem: String?
    @State private var attempts = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("File", value: file.fileName)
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
            }
            .navigationTitle("Import certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Import", action: add) }
            }
            .onAppear { isFocused = true }
        }
        .sensoryFeedback(.error, trigger: attempts)
        .presentationDetents([.medium])
    }

    private func add() {
        do {
            try model.certificates.add(p12: file.data, password: password)
            password = ""
            dismiss()
        } catch {
            problem = error.localizedDescription
            attempts += 1
        }
    }
}

struct CertificateDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let record: CertificateRecord
    @State private var isChecking = false
    @State private var revocation: RevocationStatus?

    var body: some View {
        let summary = record.summary
        List {
            Section {
                CertificateStatusLabel(summary: summary).font(.headline)
                LabeledContent("Valid from") { Text(summary.validFrom, style: .date) }
                LabeledContent("Expires") { Text(summary.validUntil, style: .date) }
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
            Section("Profiles with this certificate") {
                let profiles = model.profiles.profiles(containing: summary.fingerprint)
                if profiles.isEmpty { Text("None imported.").foregroundStyle(.secondary) }
                ForEach(profiles) { profile in
                    NavigationLink(profile.name) { ProfileDetailView(profile: profile) }
                }
            }
            Section {
                Button("Check with Apple", systemImage: "checkmark.shield", action: check).disabled(isChecking)
                if isChecking { ProgressView() }
                if let revocation { result(revocation) }
            } header: { Text("Revocation") } footer: {
                Text("Asks Apple's servers whether the certificate was revoked. Only its serial number and issuer are sent.")
            }
            Section {
                DeleteButton(title: "Remove certificate", message: "The private key is deleted from this device. Apps you already signed aren't affected.") {
                    do { try model.certificates.remove(record.id); dismiss() } catch { model.report("The certificate couldn't be removed", error) }
                }
            }
        }
        .navigationTitle("Certificate")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func check() {
        isChecking = true
        Task {
            defer { isChecking = false }
            do {
                revocation = await RevocationChecker.check(try model.certificates.identity(for: record.id).certificate)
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
