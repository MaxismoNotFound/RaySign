import RaySignKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section { CertificateHero() }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                Section { UpdatesSummaryRow(); SourcesSummaryRow() }
                Section("Recently signed") { RecentlySigned() }
            }
            .navigationTitle("RaySign")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Library", systemImage: "books.vertical") { model.showsLibrary = true }
                }
            }
            .refreshable { await model.sources.refreshAll() }
        }
    }
}

/// Certificate validity and the way into signing.
private struct CertificateHero: View {
    @Environment(AppModel.self) private var model
    @State private var shown = 0.0

    var body: some View {
        VStack(spacing: Space.large) {
            if let record = model.primaryCertificate {
                NavigationLink {
                    CertificateDetailView(record: record)
                } label: {
                    dial(record.summary)
                }
                .buttonStyle(.plain)
                .navigationLinkIndicatorVisibility(.hidden)
            } else {
                RayDial(value: 0) {
                    VStack(spacing: Space.tiny) {
                        Text("No certificate").font(.title2.weight(.semibold))
                        Text("Import a .p12 in Settings to start signing").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 220)
                }
            }
            if model.certificates.records.isEmpty {
                Button { model.tab = .settings } label: {
                    Label("Set up certificates", systemImage: "person.badge.key").frame(maxWidth: .infinity)
                }
            } else {
                Button { model.tab = .sign } label: {
                    Label("Sign an app", systemImage: "signature").frame(maxWidth: .infinity)
                }
            }
        }
        // Part of the content, so not glass. A list would otherwise tint the icon like the button.
        .buttonStyle(.borderedProminent)
        .labelStyle(.titleAndIcon)
        .controlSize(.large)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.medium)
    }

    private func dial(_ summary: CertificateSummary) -> some View {
        let status = summary.status()
        return RayDial(value: shown, tint: status == .valid ? .ray : status.color) {
            VStack(spacing: 2) {
                if status == .valid || status == .expiringSoon {
                    Text(daysLeft(summary), format: .number).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                    Text("days left").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(status.title).font(.title2.weight(.semibold))
                }
                Text(summary.commonName).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 200)
        }
        .onAppear { shown = summary.remainingLife() }
        .onChange(of: summary) { shown = summary.remainingLife() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Certificate \(summary.commonName), \(status.title), expires \(summary.validUntil.formatted(date: .long, time: .omitted))")
        .accessibilityAddTraits(.isButton)
    }

    private func daysLeft(_ summary: CertificateSummary) -> Int {
        max(0, Calendar.current.dateComponents([.day], from: Date(), to: summary.validUntil).day ?? 0)
    }
}

private struct UpdatesSummaryRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.updates.updates.count
        Button { model.tab = .updates } label: {
            LabeledContent {
                Text(count, format: .number).monospacedDigit()
            } label: {
                Label(count == 0 ? "No newer versions" : "Newer versions available", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .foregroundStyle(.primary)
    }
}

private struct SourcesSummaryRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let failed = model.sources.sources.filter { $0.problem != nil }.count
        Button { model.tab = .sources } label: {
            LabeledContent {
                if model.sources.isRefreshing { ProgressView() } else { Text(model.sources.sources.count, format: .number).monospacedDigit() }
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sources")
                        Group {
                            if failed > 0 {
                                Text("Couldn't refresh: \(failed)").foregroundStyle(.red)
                            } else if let date = model.sources.lastRefresh {
                                Text("Refreshed \(date, format: .relative(presentation: .named))")
                            } else {
                                Text("None added yet")
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "square.stack.3d.up") }
            }
        }
        .foregroundStyle(.primary)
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
                LibraryAppView(id: item.app.id)
            } label: {
                AppRow(icon: model.library.icon(for: item.app), title: item.record.signedApp?.metadata.name ?? item.app.metadata.name) {
                    Text("\(item.record.signedApp?.metadata.versionText ?? "") · \(item.record.date.formatted(.relative(presentation: .named)))")
                }
            }
        }
    }
}
