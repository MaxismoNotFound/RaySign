import Foundation

/// Downloads an IPA the user asked for. It never runs in the background and never signs or installs.
public enum IPADownloader {
    static let maximumBytes: Int64 = 6 << 30

    /// Returns a temporary file that the caller must delete.
    public static func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw SourceError.insecureURL }
        let delegate = DownloadDelegate(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    // Set before the task starts, then used only on the session's serial delegate queue.
    private var continuation: CheckedContinuation<URL, any Error>?
    private var failure: (any Error)?
    private let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func start(_ continuation: CheckedContinuation<URL, any Error>) { self.continuation = continuation }

    private func finish(_ result: Result<URL, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let isSecure = request.url?.scheme?.lowercased() == "https"
        if !isSecure { failure = SourceError.insecureURL }
        completionHandler(isSecure ? request : nil)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if max(totalBytesWritten, totalBytesExpectedToWrite) > IPADownloader.maximumBytes {
            failure = ArchiveError.tooLarge
            downloadTask.cancel()
        } else if totalBytesExpectedToWrite > 0 {
            progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let failure { return finish(.failure(failure)) }
        guard let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status == 200 else {
            return finish(.failure(SourceError.badStatus((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0)))
        }
        // The system deletes `location` as soon as this method returns.
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).ipa")
        finish(Result { try FileManager.default.moveItem(at: location, to: target); return target })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }
        finish(.failure(failure ?? (error as? URLError).map(SourceLoader.describe) ?? error))
    }
}
