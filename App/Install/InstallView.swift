import RaySignKit
import SwiftUI

struct InstallButton: View {
    @Environment(AppModel.self) private var model
    let record: SigningRecord
    var fillsWidth = false
    @State private var isPresented = false

    var body: some View {
        if let app = record.signedApp, let url = model.library.signedIPA(for: record) {
            Button { isPresented = true } label: {
                Label("Install", systemImage: "square.and.arrow.down").frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .accessibilityIdentifier("install-app")
            .sheet(isPresented: $isPresented) { InstallView(app: app.metadata, ipa: url, icon: icon) }
        }
    }

    private var icon: URL? {
        model.library.apps.first { $0.history.contains { $0.id == record.id } }.flatMap(model.library.icon)
    }
}

/// Hands one signed app to iOS and says only what RaySign really knows: how much iOS has fetched.
private struct InstallView: View {
    let app: AppMetadata
    let ipa: URL
    let icon: URL?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = Phase.checking
    @State private var install: AppInstall?

    private enum Phase: Equatable {
        case checking, untrusted, waiting, sending(Double), sent
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Group {
                if state == .untrusted { TrustView() } else { progress }
            }
            .navigationTitle("Install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task { await begin() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the Settings app, where the certificate may just have been trusted.
            if phase == .active, state == .untrusted { Task { await begin() } }
        }
        .onDisappear { install?.stop() }
    }

    private var progress: some View {
        VStack(spacing: Space.large) {
            Spacer()
            RayDial(value: fraction, tint: state == .sent ? .green : .ray) {
                VStack(spacing: Space.small) {
                    AppIcon(url: icon, size: 64)
                    Text(app.name).font(.headline).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 200)
            }
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            switch state {
            case .failed, .waiting: Button("Try again") { Task { await begin() } }.secondaryActionStyle().controlSize(.large)
            case .sent: Button("Done") { dismiss() }.primaryActionStyle().controlSize(.large)
            default: EmptyView()
            }
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(Space.large)
    }

    private var fraction: Double {
        switch state {
        case .sending(let value): value
        case .sent: 1
        default: 0
        }
    }

    private var title: LocalizedStringKey {
        switch state {
        case .checking, .untrusted: "Getting ready"
        case .waiting: "Confirm the installation"
        case .sending: "Handing the app to iOS"
        case .sent: "iOS has the app"
        case .failed: "The app couldn't be handed to iOS"
        }
    }

    private var detail: String {
        switch state {
        case .checking, .untrusted: " "
        case .waiting: "iOS asks whether to install the app. Choose Install, and keep RaySign open."
        case .sending: "Keep RaySign open until this finishes."
        case .sent: "iOS checks the signature and installs the app. Look for it on your Home Screen. If iOS reports a problem there, check that the profile includes this device."
        case .failed(let reason): reason
        }
    }

    private func begin() async {
        install?.stop()
        install = nil
        state = .checking
        do {
            let identity = try LocalIdentity.current(in: LocalIdentity.store)
            guard try identity.isTrustedByDevice() else { return state = .untrusted }
            let new = try await AppInstall(ipa: ipa, app: app, icon: icon, identity: identity) { sent in
                Task { @MainActor in advance(to: sent) }
            }
            // The sheet can close while the server starts.
            guard !Task.isCancelled else { return new.stop() }
            install = new
            state = .waiting
            BackgroundTime.extend()
            openURL(new.installerURL) { accepted in
                if !accepted { state = .failed("iOS didn't open its installer. Device management or Screen Time may block installing apps.") }
            }
        } catch { state = .failed(error.localizedDescription) }
    }

    private func advance(to sent: Double) {
        // Reports can arrive out of order.
        if case .sending(let current) = state, sent < current { return }
        if state != .sent { state = sent >= 1 ? .sent : .sending(sent) }
    }
}
