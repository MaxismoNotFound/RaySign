import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var picksFiles = false

    var body: some View {
        Group {
            if model.profiles.profiles.isEmpty {
                ContentUnavailableView {
                    Label("No provisioning profiles", systemImage: "doc.badge.gearshape")
                } description: {
                    Text("Import a .mobileprovision file from your Apple Developer account.")
                } actions: {
                    Button("Import profile") { picksFiles = true }.primaryActionStyle()
                }
            } else {
                List(model.profiles.profiles) { profile in
                    NavigationLink { ProfileDetailView(profile: profile) } label: {
                        VStack(alignment: .leading, spacing: Space.tiny) {
                            Text(profile.name).font(.body.weight(.medium))
                            Text(profile.bundleIdentifierPattern).font(.subheadline).foregroundStyle(.secondary)
                            ProfileStatus(profile: profile).font(.subheadline)
                        }
                    }
                }
            }
        }
        .navigationTitle("Profiles")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Import profile", systemImage: "plus") { picksFiles = true } }
        }
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.mobileProvision, .mobileProvisioning], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.importProfiles(urls)
            case .failure(let error): model.report("The profile couldn't be opened", error)
            }
        }
    }
}

private struct ProfileStatus: View {
    @Environment(AppModel.self) private var model
    let profile: ProvisioningProfile

    var body: some View {
        if profile.isExpired() {
            Label("Expired", systemImage: "xmark.seal.fill").foregroundStyle(.red)
        } else if !model.certificates.records.contains(where: { profile.contains(certificateFingerprint: $0.summary.fingerprint) }) {
            Label("No matching certificate imported", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else {
            Label("\(profile.distribution.title), until \(profile.expiresAt.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        }
    }
}

struct ProfileDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profile: ProvisioningProfile

    var body: some View {
        List {
            Section {
                ProfileStatus(profile: profile)
                LabeledContent("Expires") { Text(profile.expiresAt, style: .date) }
                if let created = profile.createdAt { LabeledContent("Created") { Text(created, style: .date) } }
            }
            Section("Details") {
                Fact("Name", profile.name)
                Fact("App ID", profile.applicationIdentifier)
                Fact("Team", profile.teamName)
                Fact("Team ID", profile.teamIdentifier)
                LabeledContent("Type", value: profile.distribution.title)
                LabeledContent("Platforms", value: profile.platforms.formatted())
                LabeledContent("Registered devices", value: profile.distribution == .enterprise ? "All" : profile.deviceCount.formatted())
                LabeledContent("Certificates", value: profile.certificateFingerprints.count.formatted())
                LabeledContent("Issued by Apple", value: profile.isAppleSigned ? "Yes" : "No")
                Fact("UUID", profile.id)
            }
            Section("Entitlements") {
                ForEach(profile.entitlementDescriptions, id: \.key) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.key).font(.footnote.monospaced())
                        Text(item.value).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            Section {
                DeleteButton(title: "Remove profile", message: "You can import it again from the original file.") {
                    do { try model.profiles.remove(profile.id); dismiss() } catch { model.report("The profile couldn't be removed", error) }
                }
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
    }
}
