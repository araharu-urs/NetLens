//
//  OrderedJSONParser.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation

/// Keeps key order and tells integers from doubles and booleans, which `JSONSerialization` cannot.
enum OrderedJSONParser {
    static func parse(_ data: Data) -> JSONNode? {
        var parser = Parser(bytes: [UInt8](data))
        guard let node = parser.value(depth: 0) else { return nil }
        parser.skipWhitespace()
        return parser.isAtEnd ? node : nil
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        var isAtEnd: Bool {
            index >= bytes.count
        }

        mutating func skipWhitespace() {
            while index < bytes.count, bytes[index].isJSONWhitespace {
                index += 1
            }
        }

        mutating func value(depth: Int) -> JSONNode? {
            guard depth < 512 else { return nil }
            skipWhitespace()
            guard index < bytes.count else { return nil }

            switch bytes[index] {
            case UInt8(ascii: "{"):
                return object(depth: depth)
            case UInt8(ascii: "["):
                return array(depth: depth)
            case UInt8(ascii: "\""):
                return string() == nil ? nil : .string
            case UInt8(ascii: "t"):
                return literal("true", .bool)
            case UInt8(ascii: "f"):
                return literal("false", .bool)
            case UInt8(ascii: "n"):
                return literal("null", .null)
            default:
                return number()
            }
        }

        private mutating func object(depth: Int) -> JSONNode? {
            index += 1
            var pairs: [JSONNode.Pair] = []
            skipWhitespace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
                index += 1
                return .object(pairs)
            }
            while true {
                skipWhitespace()
                guard let key = string() else { return nil }
                skipWhitespace()
                guard consume(UInt8(ascii: ":")), let value = value(depth: depth + 1) else { return nil }
                pairs.append(JSONNode.Pair(key: key, value: value))
                skipWhitespace()
                if consume(UInt8(ascii: ",")) { continue }
                return consume(UInt8(ascii: "}")) ? .object(pairs) : nil
            }
        }

        private mutating func array(depth: Int) -> JSONNode? {
            index += 1
            var elements: [JSONNode] = []
            skipWhitespace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
                index += 1
                return .array(elements)
            }
            while true {
                guard let element = value(depth: depth + 1) else { return nil }
                elements.append(element)
                skipWhitespace()
                if consume(UInt8(ascii: ",")) { continue }
                return consume(UInt8(ascii: "]")) ? .array(elements) : nil
            }
        }

        private mutating func string() -> String? {
            guard consume(UInt8(ascii: "\"")) else { return nil }
            let start = index
            var hasEscapes = false
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\""):
                    let raw = bytes[start..<index]
                    index += 1
                    guard hasEscapes else { return String(decoding: raw, as: UTF8.self) }
                    // Rare in keys; let JSONDecoder resolve escapes and surrogate pairs.
                    return try? JSONDecoder().decode(String.self, from: Data([UInt8(ascii: "\"")] + raw + [UInt8(ascii: "\"")]))
                case UInt8(ascii: "\\"):
                    hasEscapes = true
                    index += 2
                case 0x00..<0x20:
                    return nil
                default:
                    index += 1
                }
            }
            return nil
        }

        private mutating func literal(_ text: String, _ node: JSONNode) -> JSONNode? {
            let expected = Array(text.utf8)
            guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected else { return nil }
            index += expected.count
            return node
        }

        private mutating func number() -> JSONNode? {
            let start = index
            var isDouble = false
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: ".") || byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E") {
                    isDouble = true
                } else if !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte), byte != UInt8(ascii: "-"), byte != UInt8(ascii: "+") {
                    break
                }
                index += 1
            }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            guard !text.isEmpty, Double(text) != nil else { return nil }
            return isDouble ? .double : .integer
        }

        private mutating func consume(_ byte: UInt8) -> Bool {
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }
    }
}

extension UInt8 {
    var isJSONWhitespace: Bool {
        self == 0x20 || self == 0x0A || self == 0x0D || self == 0x09
    }
}

extension Data {
    /// A cheap check on the first meaningful byte, before paying for a full parse.
    var looksLikeJSON: Bool {
        let first = first { !$0.isJSONWhitespace }
        return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
    }

    var isValidJSON: Bool {
        (try? JSONSerialization.jsonObject(with: self, options: .fragmentsAllowed)) != nil
    }
}

indirect enum JSONNode: Equatable {
    case object([Pair])
    case array([JSONNode])
    case string
    case integer
    case double
    case bool
    case null

    struct Pair: Equatable {
        let key: String
        let value: JSONNode
    }
}
