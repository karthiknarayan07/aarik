/// Decodes a JSON array element-by-element while skipping malformed entries.
///
/// Valid elements are returned in order in `elements`, while malformed entries are safely discarded and counted in
/// `droppedCount`. If the root value is not a JSON array at all, decoding fails normally.
public struct LossyCodableArray<Element: Decodable>: Decodable {
    public let elements: [Element]
    public let droppedCount: Int

    public init(elements: [Element] = [], droppedCount: Int = 0) {
        self.elements = elements
        self.droppedCount = droppedCount
    }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var decoded: [Element] = []
        if let count = container.count {
            decoded.reserveCapacity(count)
        }
        var dropped = 0
        while !container.isAtEnd {
            let indexBefore = container.currentIndex
            do {
                decoded.append(try container.decode(Element.self))
            } catch {
                if (try? container.decodeNil()) == true {
                    dropped += 1
                    continue
                }
                _ = try container.decode(AnyDecodableDiscard.self)
                dropped += 1
                if container.currentIndex == indexBefore {
                    break
                }
            }
        }
        self.elements = decoded
        self.droppedCount = dropped
    }
}

extension LossyCodableArray: Sendable where Element: Sendable {}
extension LossyCodableArray: Equatable where Element: Equatable {}

/// Placeholder `Decodable` value that consumes any JSON element (object, array, string, number, bool, or null)
/// so an `UnkeyedDecodingContainer` can advance past a malformed entry.
private struct AnyDecodableDiscard: Decodable {
    private struct DynamicCodingKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    init(from decoder: any Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() { return }
            if (try? single.decode(Bool.self)) != nil { return }
            if (try? single.decode(Int64.self)) != nil { return }
            if (try? single.decode(UInt64.self)) != nil { return }
            if (try? single.decode(Double.self)) != nil { return }
            if (try? single.decode(String.self)) != nil { return }
        }
        if var unkeyed = try? decoder.unkeyedContainer() {
            while !unkeyed.isAtEnd {
                if (try? unkeyed.decodeNil()) == true { continue }
                _ = try unkeyed.decode(AnyDecodableDiscard.self)
            }
            return
        }
        if let keyed = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            for key in keyed.allKeys {
                if (try? keyed.decodeNil(forKey: key)) == true { continue }
                _ = try keyed.decode(AnyDecodableDiscard.self, forKey: key)
            }
        }
    }
}
