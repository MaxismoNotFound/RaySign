import RaySignKit
import SwiftUI

/// App icons from the library or a source, with the shape iOS uses for icons.
struct AppIcon: View {
    let url: URL?
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let url {
                RemoteImage(url: url, box: CGSize(width: size, height: size), shines: true) { placeholder }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.separator, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.225, style: .continuous) }

    private var placeholder: some View {
        Rectangle().fill(.quaternary).overlay {
            Image(systemName: "app.dashed").font(.system(size: size * 0.45)).foregroundStyle(.secondary)
        }
    }
}

/// A picture from the internet or a file that fades in once it is loaded.
struct RemoteImage<Placeholder: View>: View {
    @Environment(\.displayScale) private var scale
    let url: URL
    /// The space it has to fill, which decides how large it is decoded. A width of 0 follows from the height.
    let box: CGSize
    var mode = ContentMode.fill
    /// Whether it also shines through behind the screen.
    var shines = false
    @ViewBuilder let placeholder: Placeholder
    @State private var loaded: (url: URL, picture: Picture)?

    var body: some View {
        let picture = loaded?.url == url ? loaded?.picture : Pictures.ready(url, box: box, scale: scale)
        let shown = picture ?? Pictures.icon(url)
        ZStack {
            if let shown { shown.image.resizable().aspectRatio(contentMode: mode) } else { placeholder }
        }
        // Also while a picture that made room in memory loads again.
        .shines(shines ? shown?.glow ?? Pictures.glow(url) : nil)
        .task(id: url) {
            if let picture {
                loaded = (url, picture)
            } else if let picture = await Pictures.load(url, box: box, scale: scale), !Task.isCancelled {
                withAnimation(.smooth) { loaded = (url, picture) }
            }
        }
    }
}

/// The first three screenshots of an app, side by side.
struct ScreenshotStrip: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: Space.small) {
            ForEach(urls.prefix(3), id: \.self) { url in
                Rectangle().fill(.quaternary)
                    .overlay { RemoteImage(url: url, box: CGSize(width: 130, height: 280)) { Color.clear } }
                    .aspectRatio(9 / 19.5, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 12))
            }
        }
        .accessibilityHidden(true)
    }
}

struct AppRow<Detail: View>: View {
    let icon: URL?
    let title: String
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: Space.medium) {
            AppIcon(url: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(2)
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The top of an app's page: a large icon, with the name and the main action beside it.
struct AppHeader<Action: View>: View {
    let icon: URL?
    let title: String
    let subtitle: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: Space.large) {
            AppIcon(url: icon, size: 118)
            VStack(alignment: .leading, spacing: Space.medium) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.weight(.bold)).lineLimit(3)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                action.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).font(.subheadline.weight(.bold))
            }
            Spacer(minLength: 0)
        }
    }
}

/// A fact that can be long, such as an identifier: it wraps and can be copied.
struct Fact: View {
    let label: LocalizedStringKey
    let value: String

    init(_ label: LocalizedStringKey, _ value: String?) {
        self.label = label
        self.value = value ?? "Not stated"
    }

    var body: some View {
        LabeledContent(label) { Text(value).textSelection(.enabled).multilineTextAlignment(.trailing) }
    }
}

struct IssueRow: View {
    let issue: CompatibilityIssue

    var body: some View {
        Label {
            Text(issue.message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityLabel("\(severity): \(issue.message)")
    }

    private var symbol: String {
        switch issue.severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle"
        }
    }
    private var color: Color {
        switch issue.severity {
        case .error: .red
        case .warning: .orange
        case .note: .secondary
        }
    }
    private var severity: String {
        switch issue.severity {
        case .error: "Problem"
        case .warning: "Warning"
        case .note: "Note"
        }
    }
}

extension CertificateSummary.Status {
    var title: String {
        switch self {
        case .valid: "Valid"
        case .expiringSoon: "Expires soon"
        case .expired: "Expired"
        case .notYetValid: "Not valid yet"
        case .unusable: "Can't sign iOS apps"
        }
    }
    var symbol: String {
        switch self {
        case .valid: "checkmark.seal.fill"
        case .expiringSoon: "clock.badge.exclamationmark"
        case .expired, .unusable: "xmark.seal.fill"
        case .notYetValid: "clock"
        }
    }
    var color: Color {
        switch self {
        case .valid: .green
        case .expiringSoon, .notYetValid: .orange
        case .expired, .unusable: .red
        }
    }
}

struct CertificateStatusLabel: View {
    let summary: CertificateSummary

    var body: some View {
        let status = summary.status()
        Label(status.title, systemImage: status.symbol).foregroundStyle(status.color)
    }
}

/// Asks before something is deleted for good.
struct DeleteButton: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let action: () -> Void
    @State private var asks = false

    var body: some View {
        Button(title, systemImage: "trash", role: .destructive) { asks = true }
            .confirmationDialog(title, isPresented: $asks, titleVisibility: .visible) {
                Button(title, role: .destructive, action: action)
            } message: { Text(message) }
    }
}

extension ProvisioningProfile.Distribution {
    var title: String {
        switch self {
        case .development: "Development"
        case .adHoc: "Ad Hoc"
        case .enterprise: "In-house"
        case .appStore: "App Store"
        }
    }
}

extension AppMetadata {
    var versionText: String {
        switch (version, build) {
        case let (version?, build?): "\(version) (\(build))"
        case let (version?, nil): version
        case let (nil, build?): "Build \(build)"
        case (nil, nil): "Unknown version"
        }
    }
}

extension Int64 {
    var fileSize: String { formatted(.byteCount(style: .file)) }
}
