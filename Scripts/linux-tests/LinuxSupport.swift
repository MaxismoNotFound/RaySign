// Added to the copy of RaySignKit: what Foundation offers on Apple systems but not on Linux.
@_exported import Foundation
@_exported import FoundationNetworking

func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }

func CFBooleanGetTypeID() -> Int { 1 }
func CFGetTypeID(_ number: NSNumber) -> Int { ["c", "B"].contains(String(cString: number.objCType)) ? 1 : 0 }

extension URLSession {
    /// Loads everything first, so it doesn't show that a large answer is cut off early.
    func bytes(for request: URLRequest, delegate: (any URLSessionTaskDelegate)?) async throws -> (AsyncStream<UInt8>, URLResponse) {
        let (data, response) = try await data(for: request)
        return (AsyncStream { continuation in data.forEach { continuation.yield($0) }; continuation.finish() }, response)
    }
}

/// Stands in for Foundation's own, which can't read JSON5 on Linux.
enum JSONSerialization {
    enum Option { case json5Allowed }

    static func jsonObject(with data: Data, options: [Option]) throws -> Any {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(AnyJSON.self, from: data).value
    }

    private struct AnyJSON: Decodable {
        let value: Any
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { value = NSNull() }
            else if let flag = try? container.decode(Bool.self) { value = NSNumber(value: flag) }
            else if let number = try? container.decode(Int64.self) { value = NSNumber(value: number) }
            else if let number = try? container.decode(Double.self) { value = NSNumber(value: number) }
            else if let text = try? container.decode(String.self) { value = text }
            else if let list = try? container.decode([AnyJSON].self) { value = list.map(\.value) }
            else { value = try container.decode([String: AnyJSON].self).mapValues(\.value) }
        }
    }
}

/// Stands in for `(a as AnyObject).isEqual(b)`; run.sh rewrites those calls in the copy.
func isEqualObject(_ a: Any, _ b: Any) -> Bool { NSArray(array: [a]).isEqual(to: [b]) }
