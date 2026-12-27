import RaySignKit
import SwiftUI

/// Adds one or more sources. Each address is checked before it is saved.
struct AddSourceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    @State private var isAdding = false
    @State private var problems: [String] = []
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("https://example.com/apps.json", text: $text, axis: .vertical)
                            .lineLimit(3...10)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($isFocused)
                            .accessibilityLabel("Source addresses")
                        PasteButton(payloadType: String.self) { values in
                            Task { @MainActor in text = ([text] + values).filter { !$0.isEmpty }.joined(separator: "\n") }
                        }
                    } footer: {
                        Text("Enter one address per line. Only add sources you trust: RaySign checks the file format, not the apps.")
                    }
                    if !problems.isEmpty {
                        Section("Not added") {
                            ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                        }
                    }
                }
                .blurredRows()
            }
            .blurredScreen()
            .navigationTitle("Add source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isAdding { ProgressView() } else {
                        Button("Add") { Task { await add() } }.disabled(SourceAddress.split(text).isEmpty)
                    }
                }
            }
            .onAppear { isFocused = text.isEmpty }
        }
        .interactiveDismissDisabled(isAdding)
        .presentationDetents([.medium, .large])
        .blurredSheet()
    }

    private func add() async {
        isAdding = true
        defer { isAdding = false }
        var failed: [String] = [], messages: [String] = []
        for address in SourceAddress.split(text) {
            do { try await model.sources.add(address) } catch {
                failed.append(address)
                messages.append("\(address)\n\(error.localizedDescription)")
            }
        }
        problems = messages
        // Only what failed stays in the field, ready to correct.
        text = failed.joined(separator: "\n")
        if failed.isEmpty { dismiss() }
    }
}
