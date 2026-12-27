import SwiftUI

struct AboutView: View {
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }()

    var body: some View {
        List {
            Section {
                RayDial(value: 1) {
                    VStack(spacing: Space.tiny) {
                        Text("RaySign").font(.title.weight(.bold))
                        Text("Version \(Self.version)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 300).frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            Group {
                Section("How it works") {
                    Text("Apps are signed on this device. The original IPA is never changed, and a signed IPA is saved only after every signature in it was verified.")
                    Text("Signed apps are installed by iOS itself, which fetches them from RaySign on this device. The apps never leave it: only their name, identifier and version go to api.palera.in, which iOS needs to start an installation.")
                    Text("Pictures and details from the App Store come from Apple. To find them, RaySign sends Apple the bundle identifiers of the apps on the Home screen and of those whose page you open, also from your library.")
                    Text("iOS doesn't let apps see which apps are installed, and App Store downloads are encrypted, so they can't be re-signed.")
                }
                Section("Licenses") {
                    ForEach(License.all) { license in
                        NavigationLink(license.name) {
                            ScrollView { Text(license.text).font(.footnote.monospaced()).textSelection(.enabled).padding() }
                                .blurredScreen()
                                .navigationTitle(license.name)
                                .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                }
            }
            .blurredRows()
        }
        .blurredScreen()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct License: Identifiable {
    let name: String
    let text: String
    var id: String { name }

    /// The license files that ship in the app, one per third-party component.
    static let all: [License] = (Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Licenses") ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        .compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { License(name: url.deletingPathExtension().lastPathComponent, text: $0) }
        }
}
