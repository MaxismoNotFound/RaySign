import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A tiny web server that only this device can reach. It serves a fixed list of paths and nothing else.
/// It uses plain sockets instead of Apple's Network framework, so the tests on Linux run the real thing.
final class InstallServer: @unchecked Sendable {
    struct Resource: Sendable {
        enum Content: Sendable {
            case data(Data)
            case file(URL)
        }
        let content: Content
        let type: String
    }

    private let onProgress: @Sendable (_ path: String, _ sent: Double) -> Void
    private let onEvent: @Sendable (String) -> Void
    private let lock = NSLock()
    // Used only while holding `lock`.
    private var isStopped = false
    private var sent: [String: IndexSet] = [:]

    /// `onEvent` gets one readable line for everything that happens, to show where an installation got stuck.
    init(onProgress: @escaping @Sendable (String, Double) -> Void, onEvent: @escaping @Sendable (String) -> Void) {
        self.onProgress = onProgress
        self.onEvent = onEvent
    }

    /// Starts listening until `stop()`. `resources` gets the port, because one of them contains a full address.
    @discardableResult
    func start(serving resources: (UInt16) throws -> [String: Resource]) throws -> UInt16 {
        #if canImport(Darwin)
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard listener >= 0 else { throw InstallError.server(Self.lastProblem) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 16) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        do {
            guard isListening else { throw InstallError.server(Self.lastProblem) }
            let port = UInt16(bigEndian: address.sin_port)
            let resources = try resources(port)
            Thread { self.acceptConnections(listener, resources) }.start()
            return port
        } catch {
            close(listener)
            throw error
        }
    }

    func stop() { lock.withLock { isStopped = true } }

    // MARK: Connections

    /// Every connection gets a thread of its own, because iOS may fetch several parts at once.
    private func acceptConnections(_ listener: Int32, _ resources: [String: Resource]) {
        defer { close(listener) }
        // One connection can fail by itself. After many in a row, iOS has taken the socket away.
        var failures = 0
        while failures < 20, wait(for: POLLIN, on: listener, seconds: .infinity) {
            let client = accept(listener, nil, nil)
            if client >= 0 {
                failures = 0
                Thread { self.serve(client, resources) }.start()
            } else {
                failures += 1
            }
        }
        if !lock.withLock({ isStopped }) { onEvent("iOS closed RaySign's server: \(Self.lastProblem)") }
    }

    private func serve(_ client: Int32, _ resources: [String: Resource]) {
        defer { close(client) }
        #if canImport(Darwin)
        // Writing to a closed connection must be an error, not the end of the app.
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        guard let request = readRequest(client) else { return onEvent("A connection closed without a request") }
        guard answer(client, request, resources) else { return onEvent("The connection ended early: \(Self.lastProblem)") }
        // Closing while iOS still reads would throw away what it hasn't read yet. So this only says that
        // nothing more follows, and then waits until iOS closes its side.
        shutdown(client, Int32(SHUT_WR))
        var rest = [UInt8](repeating: 0, count: 1024)
        while wait(for: POLLIN, on: client, seconds: 30), recv(client, &rest, rest.count, 0) > 0 {}
    }

    private func readRequest(_ client: Int32) -> String? {
        var request = Data()
        var piece = [UInt8](repeating: 0, count: 4096)
        while request.count < 16 << 10, wait(for: POLLIN, on: client, seconds: 15) {
            let count = recv(client, &piece, piece.count, 0)
            guard count > 0 else { return nil }
            request.append(contentsOf: piece[..<count])
            if let end = request.range(of: Data("\r\n\r\n".utf8)) { return String(decoding: request[..<end.lowerBound], as: UTF8.self) }
        }
        return nil
    }

    /// False when the connection broke.
    private func answer(_ client: Int32, _ request: String, _ resources: [String: Resource]) -> Bool {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        func header(_ name: String) -> String? {
            lines.dropFirst().first { $0.lowercased().hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        func reply(_ status: String, _ headers: [String: String] = ["Content-Length": "0"]) -> Bool {
            // The folder in the path is secret, so only the file's name is reported.
            let file = parts.count > 1 ? parts[1].split(separator: "/").last ?? "/" : "?"
            onEvent("\(parts.first ?? "?") \(file) \(header("range") ?? "whole file") → \(status) for \(header("user-agent") ?? "an unnamed program")")
            let head = (["HTTP/1.1 \(status)", "Connection: close"] + headers.map { "\($0.key): \($0.value)" }).joined(separator: "\r\n") + "\r\n\r\n"
            return transmit(client, Data(head.utf8))
        }
        guard parts.count == 3, parts[0] == "GET" || parts[0] == "HEAD" else { return reply("405 Method Not Allowed") }
        let path = String(parts[1])
        guard let resource = resources[path] else { return reply("404 Not Found") }
        guard let body = try? Body(resource.content) else { return reply("500 Internal Server Error") }
        let range = header("range").map { Self.range($0, size: body.size) }
        if case .some(.none) = range { return reply("416 Range Not Satisfiable", ["Content-Range": "bytes */\(body.size)", "Content-Length": "0"]) }

        let served = range.flatMap { $0 } ?? 0..<body.size
        var headers = ["Content-Type": resource.type, "Content-Length": "\(served.count)", "Accept-Ranges": "bytes", "Cache-Control": "no-store"]
        if range != nil { headers["Content-Range"] = "bytes \(served.lowerBound)-\(served.upperBound - 1)/\(body.size)" }
        guard reply(range == nil ? "200 OK" : "206 Partial Content", headers) else { return false }
        if parts[0] == "HEAD" { return true }

        var rest = served
        while !rest.isEmpty {
            // A file that shrank would never finish.
            guard let chunk = try? body.read(rest.prefix(256 << 10)), !chunk.isEmpty, transmit(client, chunk) else { return false }
            let next = rest.lowerBound + chunk.count
            // Parts can overlap or arrive in any order, so only distinct bytes count.
            let count = lock.withLock {
                sent[path, default: []].insert(integersIn: rest.lowerBound..<next)
                return sent[path, default: []].count
            }
            onProgress(path, Double(count) / Double(body.size))
            rest = next..<rest.upperBound
        }
        onEvent("Sent \(served.count) of \(body.size) bytes")
        return true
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

    // MARK: Sockets

    private func transmit(_ client: Int32, _ data: Data) -> Bool {
        #if canImport(Darwin)
        let flags = MSG_DONTWAIT
        #else
        let flags = Int32(MSG_DONTWAIT) | Int32(MSG_NOSIGNAL)
        #endif
        return data.withUnsafeBytes { bytes in
            var rest = bytes[...]
            while !rest.isEmpty {
                // iOS reads slowly while it unpacks a large app.
                guard wait(for: POLLOUT, on: client, seconds: 300) else { return false }
                let count = send(client, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count, flags)
                if count > 0 { rest = rest.dropFirst(count) } else if errno != EAGAIN, errno != EINTR { return false }
            }
            return true
        }
    }

    /// False after `seconds`, after `stop()`, or when the socket is gone.
    private func wait(for event: Int32, on socket: Int32, seconds: Double) -> Bool {
        var waited = 0.0
        while !lock.withLock({ isStopped }), waited < seconds {
            var state = pollfd(fd: socket, events: Int16(event), revents: 0)
            let count = poll(&state, 1, 250)
            if count > 0 { return Int32(state.revents) & Int32(POLLNVAL) == 0 }
            if count < 0, errno != EINTR { return false }
            waited += 0.25
        }
        return false
    }

    private static var lastProblem: String { String(cString: strerror(errno)) }
}

/// Reads a resource in pieces, so a large app is never held in memory.
private final class Body {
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
        return try autoreleasepool { try file.read(upToCount: range.count) ?? Data() }
    }
}
