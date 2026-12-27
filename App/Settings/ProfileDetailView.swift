import RaySignKit
import SwiftUI

struct ProfileStatus: View {
    @Environment(AppModel.self) private var model
    let profile: ProvisioningProfile

    var body: some View {
        if profile.isExpired() {
            Label("Expired", systemImage: "xmark.seal.fill").foregroundStyle(.red)
        } else if !model.hasCertificate(profile) {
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
            Group {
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
            .blurredRows()
        }
        .blurredScreen()
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
    }
}
