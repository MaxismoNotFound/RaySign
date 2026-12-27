import CoreTransferable
import RaySignKit
import SwiftUI
import UniformTypeIdentifiers

struct SigningProgressView: View {
    let progress: SigningProgress?
    let cancel: () -> Void

    var body: some View {
        let fraction = progress?.fraction ?? 0
        VStack(spacing: Space.huge) {
            Spacer()
            RayDial(value: fraction) {
                VStack(spacing: 2) {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText(value: fraction))
                    Text(progress?.phase.title ?? "Opening the certificate").font(.headline)
                    Text(progress?.detail ?? " ").font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .animates(fraction)
                .frame(maxWidth: 240)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Text("Keep RaySign open until it finishes.").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel, action: cancel).secondaryActionStyle().controlSize(.large)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(Space.large)
    }
}

extension SigningProgress.Phase {
    var title: String {
        switch self {
        case .preparing: "Checking the archive"
        case .extracting: "Extracting"
        case .modifying: "Applying options"
        case .signing: "Signing"
        case .verifying: "Verifying signatures"
        case .packaging: "Packaging"
        case .checking: "Checking the result"
        }
    }
}

struct SigningResultView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.installsAfterSigning) private var installsAfterSigning = false
    let record: SigningRecord
    @State private var installs = false

    var body: some View {
        ScrollViewReader { list in
            List {
                if let app = record.signedApp {
                    Section {
                        Group {
                            if installs {
                                VStack(spacing: Space.large) {
                                    InstallStatus(record: record, app: app.metadata)
                                    InstallActions(record: record, app: app.metadata)
                                }
                            } else {
                                RayDial(value: 1, tint: .green) {
                                    VStack(spacing: Space.tiny) {
                                        Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green).bouncesOnAppear()
                                        Text(record.isSigned ? "Signed and verified" : "Modified, not signed").font(.title2.weight(.semibold)).accessibilityIdentifier("signing-result")
                                        Text(app.metadata.name).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: 340).frame(maxWidth: .infinity)
                        .id("status")
                    }
                    .listRowBackground(Color.clear)
                    Group {
                        if installs { Section { InstallDetails() } footer: { InstallNote() } }
                        Section { ExportButton(record: record) }
                        SignedAppFacts(app: app)
                    }
                    .blurredRows()
                }
            }
            .animates(installs)
            .animates(model.installing.state)
            .floatingBar {
                HStack(spacing: Space.medium) {
                    Button("Done") { model.signing.reset(); model.showsSigning = false }.secondaryActionStyle()
                    if !installs { InstallButton(record: record, fillsWidth: true, action: install).primaryActionStyle() }
                }
                .controlSize(.large)
            }
            .onChange(of: installs) { withAnimation { list.scrollTo("status", anchor: .top) } }
        }
        // On the list and not in its rows, which come and go while scrolling.
        .onAppear { if installsAfterSigning, !installs, model.canInstall(record) { install() } }
        .onDisappear { if installs { model.installing.screenClosed() } }
    }

    private func install() {
        installs = true
        model.installing.start(record)
    }
}

struct SignedAppFacts: View {
    let app: SignedApp

    var body: some View {
        // Apps that were only modified have no signature to check.
        if app.verification != VerificationReport() {
            Section("Verification") {
                LabeledContent("Binaries checked", value: app.verification.binaries.formatted())
                LabeledContent("Bundles checked", value: app.verification.bundles.formatted())
                LabeledContent("Files checked", value: app.verification.sealedFiles.formatted())
            }
        }
        if !app.removedEntitlements.isEmpty {
            Section {
                ForEach(app.removedEntitlements.keys.sorted(), id: \.self) { identifier in
                    VStack(alignment: .leading, spacing: Space.tiny) {
                        Text(identifier).font(.subheadline.weight(.medium))
                        Text((app.removedEntitlements[identifier] ?? []).joined(separator: "\n")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Capabilities left out")
            } footer: {
                Text("The profile doesn't grant these, so the related features won't work in the signed app.")
            }
        }
    }
}

struct SigningFailureView: View {
    @Environment(AppModel.self) private var model
    let reason: String

    var body: some View {
        ContentUnavailableView {
            Label("The app wasn't signed", systemImage: "xmark.octagon").bouncesOnAppear()
        } description: {
            Text(reason).textSelection(.enabled)
        } actions: {
            Button("Back to settings") { model.signing.reset() }.primaryActionStyle()
        }
    }
}

/// Shares a signed IPA under a readable name; the share sheet includes Save to Files.
struct ExportButton: View {
    @Environment(AppModel.self) private var model
    let record: SigningRecord

    var body: some View {
        if let app = record.signedApp, let url = model.library.signedIPA(for: record) {
            ShareLink(item: ExportedIPA(url: url, name: app.metadata.exportName), preview: SharePreview(app.metadata.name)) {
                Label("Export IPA", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("export-ipa")
        }
    }
}

struct ExportedIPA: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .ipa) { SentTransferredFile($0.url) }.suggestedFileName { $0.name }
    }
}

private extension AppMetadata {
    var exportName: String {
        let text = "\(name)-\(version ?? "signed")"
        let safe = text.map { $0.isLetter || $0.isNumber || "-._ ".contains($0) ? $0 : "-" }
        return String(safe) + ".ipa"
    }
}
