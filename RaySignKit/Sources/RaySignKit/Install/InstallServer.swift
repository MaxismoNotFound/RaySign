import Foundation
import Network
import Security

/// A tiny web server that only this device can reach. It serves a fixed list of paths and nothing else.
public final class InstallServer: @unchecked Sendable {
    public struct Resource: Sendable {
        enum Content: Sendable {
            case data(Data)
            case file(URL)
        }
        let content: Content
        let type: String
    }

    // Every property below is used only on `queue`, except the immutable ones.
    private let queue = DispatchQueue(label: "app.raysign.install-server")
    private let onProgress: @Sendable (_ path: String, _ sent: Double) -> Void
    private let listener: NWListener
    private var resources: [String: Resource] = [:]
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    /// Uses HTTPS with `identity`, or plain HTTP without one.
    init(identity: LocalIdentity?, onProgress: @escaping @Sendable (String, Double) -> Void = { _, _ in }) throws {
        self.onProgress = onProgress
        var tls: NWProtocolTLS.Options?
        if let identity {
            guard let secure = sec_identity_create(try identity.open()) else { throw InstallError.identity("iOS couldn't use its key.") }
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, secure)
            tls = options
        }
        let parameters = NWParameters(tls: tls)
        parameters.requiredInterfaceType = .loopback
        do { listener = try NWListener(using: parameters) } catch { throw InstallError.server(error.localizedDescription) }
    }

    /// Starts listening and returns the port. `resources` gets the port, because a manifest contains full addresses.
    @discardableResult
    func start(serving resources: @escaping @Sendable (UInt16) throws -> [String: Resource]) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, any Error>) in
            queue.async { [self] in
                var pending: CheckedContinuation<UInt16, any Error>? = continuation
                listener.newConnectionHandler = { [weak self] in self?.accept($0) }
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let port = listener.port?.rawValue ?? 0
                        do {
                            self.resources = try resources(port)
                            pending?.resume(returning: port)
                        } catch {
                            pending?.resume(throwing: error)
                            listener.cancel()
                        }
                    case .failed(let error), .waiting(let error):
                        pending?.resume(throwing: InstallError.server(error.localizedDescription))
                        listener.cancel()
                    case .cancelled: pending?.resume(throwing: CancellationError())
                    default: return
                    }
                    pending = nil
                }
                listener.start(queue: queue)
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            listener.cancel()
            connections.values.forEach { $0.cancel() }
            connections = [:]
        }
    }

    deinit { listener.cancel() }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .waiting: connection.cancel()
            case .cancelled: connections[ObjectIdentifier(connection)] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        readRequest(connection, Data())
    }

    private func readRequest(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 << 10) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let request = received + (data ?? Data())
            if let end = request.range(of: Data("\r\n\r\n".utf8)) {
                answer(connection, String(decoding: request[..<end.lowerBound], as: UTF8.self))
            } else if error != nil || isComplete || request.count > 16 << 10 {
                connection.cancel()
            } else {
                readRequest(connection, request)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[0] == "GET" || parts[0] == "HEAD" else { return send(connection, "405 Method Not Allowed") }
        let path = String(parts[1])
        guard let resource = resources[path] else { return send(connection, "404 Not Found") }

        let body: Body
        do { body = try Body(resource.content) } catch { return send(connection, "500 Internal Server Error") }
        let range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }.map { Self.range($0.dropFirst(6), size: body.size) }
        if case .some(.none) = range { return send(connection, "416 Range Not Satisfiable", ["Content-Range": "bytes */\(body.size)"]) }

        let served = range.flatMap { $0 } ?? 0..<body.size
        var headers = ["Content-Type": resource.type, "Content-Length": "\(served.count)", "Accept-Ranges": "bytes", "Cache-Control": "no-store"]
        if range != nil { headers["Content-Range"] = "bytes \(served.lowerBound)-\(served.upperBound - 1)/\(body.size)" }
        let isHead = parts[0] == "HEAD"
        send(connection, range == nil ? "200 OK" : "206 Partial Content", headers, isLast: isHead) { [weak self] in
            self?.stream(connection, path, body, served)
        }
    }

    /// One `bytes=` range of a file with `size` bytes, or nil when it can't be served.
    static func range(_ header: some StringProtocol, size: Int) -> Range<Int>? {
        let text = header.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("bytes="), !text.contains(",") else { return nil }
        let bounds = text.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        switch (Int(bounds[0]), Int(bounds[1])) {
        case let (first?, last?): return first <= last && first < size ? first..<(min(last, size - 1) + 1) : nil
        case let (first?, nil): return bounds[1].isEmpty && first < size ? first..<size : nil
        case let (nil, suffix?): return bounds[0].isEmpty && suffix > 0 && size > 0 ? max(0, size - suffix)..<size : nil
        default: return nil
        }
    }

    private func send(_ connection: NWConnection, _ status: String, _ headers: [String: String] = ["Content-Length": "0"], isLast: Bool = true, then next: (@Sendable () -> Void)? = nil) {
        let head = (["HTTP/1.1 \(status)", "Connection: close"] + headers.map { "\($0.key): \($0.value)" }).joined(separator: "\r\n") + "\r\n\r\n"
        connection.send(content: Data(head.utf8), contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: isLast, completion: .contentProcessed { error in
            if error != nil || isLast { connection.cancel() } else { next?() }
        })
    }

    private func stream(_ connection: NWConnection, _ path: String, _ body: Body, _ rest: Range<Int>) {
        let chunk: Data
        do { chunk = try body.read(rest.prefix(256 << 10)) } catch { return connection.cancel() }
        let next = rest.lowerBound + chunk.count
        let isLast = next >= rest.upperBound
        // A file that shrank would never finish.
        guard isLast || !chunk.isEmpty else { return connection.cancel() }
        connection.send(content: chunk, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: isLast, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else { return connection.cancel() }
            onProgress(path, body.size == 0 ? 1 : Double(next) / Double(body.size))
            if isLast { connection.cancel() } else { stream(connection, path, body, next..<rest.upperBound) }
        })
    }
}

/// Reads a resource in pieces, so a large app is never held in memory.
private final class Body: @unchecked Sendable {
    let size: Int
    private let data: Data
    private let file: FileHandle?

    init(_ content: InstallServer.Resource.Content) throws {
        switch content {
        case .data(let data):
            self.data = data
            file = nil
            size = data.count
        case .file(let url):
            data = Data()
            let file = try FileHandle(forReadingFrom: url)
            size = Int(try file.seekToEnd())
            self.file = file
        }
    }

    deinit { try? file?.close() }

    func read(_ range: Range<Int>) throws -> Data {
        guard let file else { return data.subdata(in: range) }
        try file.seek(toOffset: UInt64(range.lowerBound))
        return try file.read(upToCount: range.count) ?? Data()
    }
}
