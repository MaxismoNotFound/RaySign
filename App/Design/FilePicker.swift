import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Gives `onPick` copies of the files the user chooses, and deletes the copies afterwards.
    ///
    /// Use this instead of `fileImporter`, which asks for the original file. When RaySign was signed
    /// with someone's own certificate, iOS can't hand that over, and tapping a file does nothing.
    func filePicker(
        isPresented: Binding<Bool>, types: [UTType], allowsMultipleSelection: Bool = false,
        onPick: @escaping @MainActor ([URL]) async -> Void
    ) -> some View {
        modifier(FilePicker(isPresented: isPresented, types: types, allowsMultipleSelection: allowsMultipleSelection, onPick: onPick))
    }
}

private struct FilePicker: ViewModifier {
    @Binding var isPresented: Bool
    let types: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: @MainActor ([URL]) async -> Void
    @State private var picked: [URL] = []

    func body(content: Content) -> some View {
        // Delivers after the picker has closed, because `onPick` may present a sheet of its own.
        content.sheet(isPresented: $isPresented, onDismiss: deliver) {
            DocumentPicker(types: types, allowsMultipleSelection: allowsMultipleSelection) { urls in
                picked = urls
                // The picker also closes itself, possibly before it reports the files.
                if isPresented { isPresented = false } else { deliver() }
            }
            .ignoresSafeArea()
        }
    }

    private func deliver() {
        guard !picked.isEmpty else { return }
        let urls = picked
        picked = []
        Task {
            await onPick(urls)
            // A copy may hold a private key. iOS clears this temporary folder too, only later.
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }
}

private struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let allowsMultipleSelection: Bool
    /// Gets an empty list when the user cancels.
    let onFinish: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: ([URL]) -> Void
        init(onFinish: @escaping ([URL]) -> Void) { self.onFinish = onFinish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onFinish(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onFinish([]) }
    }
}
