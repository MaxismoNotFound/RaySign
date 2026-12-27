import Foundation

public enum SourceResponse: Sendable, Equatable {
    case notModified
    case content(Data, etag: String?)
}

/// Fetches source files. Kept behind a protocol so tests can simulate servers.
public protocol SourceLoading: Sendable {
    func load(_ url: URL, etag: String?) async throws -> SourceResponse
}

public struct SourceLoader: SourceLoading {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        // Only for silence. A large source may take as long as it needs.
        configuration.timeoutIntervalForRequest = 20
        // RaySign keeps its own copy and revalidates it with the ETag.
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    public func load(_ url: URL, etag: String?) async throws -> SourceResponse {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        do {
            let (data, response) = try await session.data(for: request, delegate: SecureRedirects())
            guard let response = response as? HTTPURLResponse else { throw SourceError.unreachable("") }
            if response.statusCode == 304, etag != nil { return .notModified }
            guard response.statusCode == 200 else {
                // The delegate stops redirects to insecure addresses, which leaves the redirect itself as the answer.
                throw (300..<400).contains(response.statusCode) ? SourceError.insecureURL : SourceError.badStatus(response.statusCode)
            }
            return .content(data, etag: response.value(forHTTPHeaderField: "ETag"))
        } catch let error as URLError {
            throw Self.describe(error)
        }
    }

    static func describe(_ error: URLError) -> any Error {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: SourceError.offline
        case .cancelled: CancellationError()
        default: SourceError.unreachable(error.localizedDescription)
        }
    }
}

/// Follows redirects only to https addresses.
final class SecureRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}
