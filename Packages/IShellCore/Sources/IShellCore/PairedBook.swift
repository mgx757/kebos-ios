import Foundation

/// A record the phone keeps about one paired PC. `pcID` names the PC itself
/// (its certificate), not this phone, so pairing again with the same PC
/// replaces its record instead of adding a second one.
public protocol PairedRecord: Codable, Equatable, Sendable {
    var pcID: String { get }
}

/// The PCs this phone is paired with and which one is in use.
public struct PairedBook<Record: PairedRecord>: Codable, Equatable, Sendable {
    public private(set) var records: [Record]
    public private(set) var selectedID: String?

    public init(records: [Record] = [], selectedID: String? = nil) {
        self.records = records
        self.selectedID = selectedID
        normalize()
    }

    public var selected: Record? { records.first { $0.pcID == selectedID } }
    public var isEmpty: Bool { records.isEmpty }

    /// Adds a PC and makes it the one in use. The same PC again replaces its record in place.
    public mutating func add(_ record: Record) {
        if let index = records.firstIndex(where: { $0.pcID == record.pcID }) {
            records[index] = record
        } else {
            records.append(record)
        }
        selectedID = record.pcID
    }

    /// Switches to a PC the book holds. Anything else is ignored.
    @discardableResult
    public mutating func select(_ id: String) -> Bool {
        guard records.contains(where: { $0.pcID == id }) else { return false }
        selectedID = id
        return true
    }

    /// Removes a PC. When it was the one in use, the first one left takes over.
    public mutating func remove(_ id: String) {
        records.removeAll { $0.pcID == id }
        if selectedID == id { selectedID = records.first?.pcID }
    }

    /// A book read from storage may name a PC that is gone, or hold the same PC twice.
    private mutating func normalize() {
        var seen = Set<String>()
        records = records.filter { seen.insert($0.pcID).inserted }
        if selected == nil { selectedID = records.first?.pcID }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        self.init(
            records: try container.decodeIfPresent([Record].self, forKey: .records) ?? [],
            selectedID: try container.decodeIfPresent(String.self, forKey: .selectedID))
    }

    private enum Keys: String, CodingKey { case records, selectedID }
}
