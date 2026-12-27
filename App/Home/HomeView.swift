import RaySignKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showsCertificate = false
    /// A new one deals other cards.
    @State private var seed = Int.random(in: 0 ... .max)

    var body: some View {
        NavigationStack {
            List {
                DiscoverSection(seed: seed)
                Group {
                    Section("Updates") { NewestUpdates() }
                    Section("Recently signed") { RecentlySigned() }
                }
                .blurredRows()
            }
            .blurredScreen()
            .navigationTitle("RaySign")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showsCertificate.toggle() } label: { CertificateButtonLabel() }
                        .accessibilityIdentifier("certificate-button")
                        // A popover grows out of its button by itself, and respects Reduce Motion.
                        .popover(isPresented: $showsCertificate) {
                            CertificateClock().presentationCompactAdaptation(.popover)
                        }
                }
            }
            .refreshable {
                await model.sources.refreshAll()
                seed = .random(in: 0 ... .max)
            }
            .sourceDestinations()
            .navigationDestination(for: String.self) { UpdateDetailView(id: $0) }
            .animates(model.updates.updates.map(\.id))
            .animates(model.library.history.map(\.record.id))
        }
        .zoomScope()
    }
}

private extension CertificateSummary.Status {
    var rayColor: Color { self == .valid ? .ray : color }
}

private struct CertificateButtonLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.primaryCertificate?.summary, status = summary?.status()
        Label {
            Text("Certificate, \(status?.title ?? "none imported")")
        } icon: {
            LightRaysIcon(value: summary?.remainingLife() ?? 0, tint: status?.rayColor ?? .ray)
        }
    }
}

/// How long the certificate still lasts.
private struct CertificateClock: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownDays = 0

    var body: some View {
        VStack(spacing: Space.large) {
            if let record = model.primaryCertificate {
                let status = record.summary.status()
                LightRays(value: record.summary.remainingLife(), symbol: status.symbol, tint: status.rayColor)
                facts(record, status)
            } else {
                LightRays(value: 0, symbol: "person.badge.key", tint: .ray)
                Text("No certificate").font(.headline)
                Button("Set up certificates") { dismiss(); model.tab = .settings }.buttonStyle(.borderedProminent)
            }
        }
        // Narrower screens may squeeze it.
        .frame(minWidth: 240, idealWidth: 330, maxWidth: 330)
        .padding(Space.large)
    }

    private func facts(_ record: CertificateRecord, _ status: CertificateSummary.Status) -> some View {
        VStack(spacing: 2) {
            if status == .valid || status == .expiringSoon {
                Text(shownDays, format: .number).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                    .contentTransition(.numericText(value: Double(shownDays)))
                Text("days left").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(status.title).font(.title2.weight(.semibold))
            }
            Text(record.name).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Certificate \(record.name), \(status.title), expires \(record.summary.validUntil.formatted(date: .long, time: .omitted))")
        .accessibilityIdentifier("certificate-clock")
        .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 0.9)) { shownDays = daysLeft(record.summary) } }
    }

    private func daysLeft(_ summary: CertificateSummary) -> Int {
        max(0, Calendar.current.dateComponents([.day], from: Date(), to: summary.validUntil).day ?? 0)
    }
}

private struct NewestUpdates: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let updates = model.updates.updates
        if updates.isEmpty { Text("No newer versions.").foregroundStyle(.secondary) }
        ForEach(updates.prefix(3)) { UpdateRow(update: $0) }
        if updates.count > 3 { Button("Show all \(updates.count)") { model.tab = .updates } }
    }
}

private struct RecentlySigned: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = model.library.history.filter { $0.record.signedApp != nil }.prefix(5)
        if recent.isEmpty {
            Text("Apps you sign appear here.").foregroundStyle(.secondary)
        }
        ForEach(recent, id: \.record.id) { item in
            NavigationLink {
                LibraryAppView(id: item.app.id).zooms(from: item.record.id)
            } label: {
                AppRow(icon: model.library.icon(for: item.app), title: item.record.signedApp?.metadata.name ?? item.app.metadata.name) {
                    Text("\(item.record.signedApp?.metadata.versionText ?? "") · \(item.record.date.formatted(.relative(presentation: .named)))")
                }
                .zoomSource(item.record.id)
            }
        }
    }
}
