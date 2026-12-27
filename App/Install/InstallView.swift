import RaySignKit
import SwiftUI

struct InstallButton: View {
    @Environment(AppModel.self) private var model
    let record: SigningRecord
    var fillsWidth = false
    /// Whether the button is filled with the accent color, or a plain row of a list.
    var isFilled = true
    /// Nil opens the install screen.
    var action: (() -> Void)?

    var body: some View {
        if model.canInstall(record) {
            Button { if let action { action() } else { model.installRecord = record } } label: {
                Label {
                    Text("Install")
                } icon: {
                    // Lists give symbols the accent color, which can't be seen on a button of that color.
                    Image(systemName: "square.and.arrow.down").foregroundStyle(isFilled ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                }
                .frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .accessibilityIdentifier("install-app")
        }
    }
}

/// The install screen for an app that was signed before. After signing, the same parts show on the signing screen.
struct InstallView: View {
    let record: SigningRecord
    let app: AppMetadata

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.large) {
                Spacer()
                InstallStatus(record: record, app: app)
                Spacer()
                InstallActions(record: record, app: app)
                InstallDetails()
                InstallNote().multilineTextAlignment(.center)
            }
            .animates(model.installing.state)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .padding(Space.large)
            .blurredScreen()
            .navigationTitle("Install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { if !model.installing.isActive(for: record) { model.installing.start(record) } }
        .onDisappear { model.installing.screenClosed() }
        .blurredSheet()
    }
}

/// Shows what RaySign really knows about an installation: how much iOS has fetched, and
/// then how much of it iOS has installed.
struct InstallStatus: View {
    let record: SigningRecord
    let app: AppMetadata

    @Environment(AppModel.self) private var model

    private var session: InstallSession { model.installing }
    private var state: InstallSession.State { session.state }
    private var icon: URL? {
        model.library.apps.first { $0.history.contains { $0.id == record.id } }.flatMap(model.library.icon)
    }

    var body: some View {
        VStack(spacing: Space.large) {
            dial
            VStack(spacing: Space.small) {
                Text(title).font(.title3.weight(.semibold))
                if let share {
                    Text(share, format: .percent.precision(.fractionLength(0)))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText(value: share))
                        .animates(share)
                        .accessibilityIdentifier("install-share")
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .id(title)
            .transition(.opacity.combined(with: .scale(0.95)))
        }
        .animates(title)
        .sensoryFeedback(.success, trigger: isDone) { _, isDone in isDone }
    }

    private var dial: some View {
        RayDial(value: isDone || isClosing ? 1 : share ?? 0, tint: isDone ? .green : .ray) {
            VStack(spacing: Space.small) {
                AppIcon(url: icon, size: 72)
                    .breathes(state == .preparing || state == .waiting)
                    .overlay(alignment: .bottomTrailing) {
                        if isDone {
                            Image(systemName: "checkmark.circle.fill").font(.title2)
                                .symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                                .bouncesOnAppear()
                                .offset(x: Space.small, y: Space.small)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(app.name).font(.headline).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 200)
        }
    }

    private var isDone: Bool { state == .installed || state == .sent }

    /// iOS has the whole new RaySign.
    private var isClosing: Bool { session.replacesRaySign && session.isHandedOver }

    /// Each of the two steps goes from 0 to 1.
    private var share: Double? {
        switch state {
        case .sending(let value): value
        case .installing(let value): isClosing ? nil : value
        default: nil
        }
    }

    private var title: String {
        switch state {
        case .preparing: "Getting ready"
        case .waiting: "Tap Install when iOS asks"
        case .sending: "Handing the app to iOS"
        case .installing: isClosing ? "RaySign closes now" : "iOS is installing the app"
        case .installed: "iOS has finished"
        case .sent: "Look at your Home Screen"
        case .failed: "The installation didn't start"
        }
    }

    private var detail: String {
        switch state {
        case .preparing: " "
        case .waiting where session.replacesRaySign, .sending where session.replacesRaySign:
            "iOS can't replace RaySign while it is open. It closes by itself once iOS has the new version, so don't close it before."
        case .installing where isClosing: "iOS then replaces it. Open it from the Home Screen when its icon is ready."
        case .waiting, .sending: "You can go to the Home Screen meanwhile. Don't close RaySign in the app switcher."
        case .installing: "The icon on the Home Screen shows the same progress."
        case .installed: "\(app.name) is on the Home Screen. If iOS reported a problem instead, check that the profile includes this device."
        case .sent: "iOS has the app and finishes the installation there. If iOS reports a problem, check that the profile includes this device."
        case .failed(let reason): reason
        }
    }
}

/// What the user can do at each step.
struct InstallActions: View {
    let record: SigningRecord
    let app: AppMetadata

    @Environment(AppModel.self) private var model
    @State private var opensTooEarly = false

    private var session: InstallSession { model.installing }

    var body: some View {
        Group {
            switch session.state {
            case .preparing, .sending, .installing: EmptyView()
            case .waiting:
                VStack(spacing: Space.small) {
                    Text(hint)
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: Space.medium) {
                        Button("Try again") { session.start(record) }
                        Button("Use Safari", systemImage: "safari") { session.openSafari() }
                    }
                    .secondaryActionStyle()
                }
            case .failed: Button("Try again") { session.start(record) }.primaryActionStyle().controlSize(.large)
            case .installed, .sent:
                HStack(spacing: Space.medium) {
                    if model.library.signedIPA(for: record) != nil { Button("Install again") { session.start(record) }.secondaryActionStyle() }
                    Button("Open") { opensTooEarly = !SystemApps.open(app.bundleIdentifier) }.primaryActionStyle().accessibilityIdentifier("open-app")
                }
                .controlSize(.large)
            }
        }
        .alert("\(app.name) isn't ready yet", isPresented: $opensTooEarly) { Button("OK") {} } message: {
            Text("iOS may still be installing it. Its icon on the Home Screen shows the progress.")
        }
    }

    private var hint: LocalizedStringKey {
        if !session.isTakingLong { return "Nothing happened?" }
        return session.replacesRaySign
            ? "iOS hasn't asked for the new version yet. If you tapped Install, go to the Home Screen, but don't close RaySign in the app switcher."
            : "iOS hasn't asked RaySign for the app yet. If you tapped Install, turn off any VPN or ad blocker, or use Safari."
    }
}

/// The steps so far, for finding out where an installation got stuck.
struct InstallDetails: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.installing.log.isEmpty {
            DisclosureGroup("Details") {
                ScrollView {
                    Text(model.installing.log.joined(separator: "\n")).font(.caption2.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = model.installing.log.joined(separator: "\n") }
                    // Otherwise a tap anywhere in a list's row would copy.
                    .buttonStyle(.borderless)
            }
            .font(.subheadline)
        }
    }
}

struct InstallNote: View {
    var body: some View {
        Text("The app goes straight from RaySign to iOS. Only its name, bundle identifier and version are sent to api.palera.in, because iOS needs an online service to start an installation.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
