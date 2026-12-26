import RaySignKit
import SwiftUI

extension LocalIdentity {
    static let store = KeychainSecretStore(service: "app.raysign.install")
}

/// Some iOS versions leave RaySign when an installation starts. This keeps the local server alive for
/// the short time iOS grants.
@MainActor
enum BackgroundTime {
    static func extend() {
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask { end() }
        Task {
            try? await Task.sleep(for: .seconds(25))
            end()
        }
    }
}

/// The one-time setup that lets iOS install apps from RaySign.
struct TrustView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var isTrusted = false
    @State private var offer: TrustProfileOffer?

    var body: some View {
        List {
            Section {
                Label(isTrusted ? "Ready to install apps" : "Needs a one-time setup", systemImage: isTrusted ? "checkmark.seal.fill" : "lock.shield")
                    .foregroundStyle(isTrusted ? Color.green : .primary)
            } footer: {
                Text("iOS installs apps only from a secure address that it trusts. RaySign has made a certificate for that on this device.")
            }
            if !isTrusted {
                Section("1. Get the profile") {
                    Text("Safari opens and asks to download a profile. Choose Allow, then come back.")
                    Button("Get the profile", systemImage: "arrow.down.doc") { Task { await openProfile() } }
                }
                Section("2. Install it") {
                    Text("Open the Settings app, tap Profile Downloaded, then Install.")
                }
                Section("3. Trust it") {
                    Text("In Settings, open General, About, Certificate Trust Settings. Turn on RaySign Local Install.")
                }
            }
            Section("What you're trusting") {
                Text("The certificate is valid only for this device's own address, localhost. It can't be used for websites, and RaySign destroyed the key that could issue others.")
                Text("To remove it, open Settings, General, VPN & Device Management, RaySign Local Install.")
            }
        }
        .task { refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .onDisappear { offer?.stop() }
    }

    private func refresh() {
        do { isTrusted = try LocalIdentity.current(in: LocalIdentity.store).isTrustedByDevice() } catch {
            model.report("The certificate couldn't be checked", error)
        }
    }

    private func openProfile() async {
        do {
            offer?.stop()
            let new = try await TrustProfileOffer(LocalIdentity.current(in: LocalIdentity.store))
            offer = new
            BackgroundTime.extend()
            openURL(new.url) { accepted in
                if !accepted { model.notice = Notice(title: "Safari couldn't be opened", message: "The profile has to be downloaded with Safari.") }
            }
        } catch { model.report("The profile couldn't be offered", error) }
    }
}
