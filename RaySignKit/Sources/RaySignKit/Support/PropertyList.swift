import Foundation

/// Loosely typed property list access. Values come from untrusted bundles, so every read is checked.
public typealias PropertyList = [String: Any]

enum PropertyListFile {
    static func decode(_ data: Data) throws -> (PropertyList, PropertyListSerialization.PropertyListFormat) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let value = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        guard let dictionary = value as? PropertyList else { throw CocoaError(.propertyListReadCorrupt) }
        return (dictionary, format)
    }

    static func read(_ url: URL) throws -> PropertyList {
        try decode(Data(contentsOf: url)).0
    }

    /// Edits a property list in place and keeps its format. Writes only when `edit` returns true.
    static func update(_ url: URL, _ edit: (inout PropertyList) throws -> Bool) throws {
        var (dictionary, format) = try decode(Data(contentsOf: url))
        guard try edit(&dictionary) else { return }
        // OpenStep text (old .strings files) can be read but not written.
        let writable = format == .openStep ? .binary : format
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: writable, options: 0)
            .write(to: url, options: .atomic)
    }

    static func xml(_ dictionary: PropertyList) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }
}
