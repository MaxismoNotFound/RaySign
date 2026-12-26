import RaySignKit
import SwiftUI

/// App icons from the library or a source, with the shape iOS uses for icons.
struct AppIcon: View {
    let url: URL?
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let url, url.isFileURL, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url, !url.isFileURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { placeholder }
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
