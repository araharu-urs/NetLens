//
//  CodableGenerator.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation

/// Turns a JSON sample into Swift `Codable` structs: `let` properties in camelCase, `CodingKeys` when a key differs (ADR-023).
enum CodableGenerator {
    enum GenerationError: Error, LocalizedError {
        case invalidJSON

        var errorDescription: String? {
            "The body is not valid JSON."
        }
    }

    @concurrent
    static func render(_ data: Data, rootName: String) async throws -> String {
        try generate(from: data, rootName: rootName)
    }

    static func generate(from data: Data, rootName: String = "Response") throws -> String {
        guard let node = OrderedJSONParser.parse(data) else { throw GenerationError.invalidJSON }

        var builder = Builder()
        let root = Naming.typeName(rootName).nonEmpty ?? "Response"
        builder.reserve(root)

        switch node {
        case .object(let pairs):
            _ = builder.makeStruct(from: [pairs], name: root, reserved: true)
            return builder.render()
        default:
            let (type, isOptional) = builder.type(for: [node], suggestedName: root)
            let alias = "typealias \(root) = \(builder.swiftType(type))\(isOptional ? "?" : "")"
            return ([alias] + builder.renderedStructs()).joined(separator: "\n\n") + "\n"
        }
    }
}

private struct Builder {
    indirect enum FieldType: Equatable {
        case string
        case int
        case double
        case bool
        case unknown
        case object(Int)
        case array(FieldType, optionalElements: Bool)
    }

    struct Field {
        let key: String
        let name: String
        let type: FieldType
        let isOptional: Bool
    }

    struct StructDefinition {
        let name: String
        var fields: [Field] = []
    }

    private(set) var structs: [StructDefinition] = []
    private var usedNames: Set<String> = []

    mutating func reserve(_ name: String) {
        usedNames.insert(name)
    }

    /// Merges every sample seen for one position: missing keys and nulls become optionals.
    mutating func type(for nodes: [JSONNode], suggestedName: String) -> (FieldType, isOptional: Bool) {
        let values = nodes.filter { $0 != .null }
        let hasNull = values.count < nodes.count
        guard let first = values.first else { return (.unknown, true) }

        let objects = values.compactMap { node -> [JSONNode.Pair]? in
            if case .object(let pairs) = node { pairs } else { nil }
        }
        if objects.count == values.count {
            return (.object(makeStruct(from: objects, name: suggestedName)), hasNull)
        }

        let arrays = values.compactMap { node -> [JSONNode]? in
            if case .array(let elements) = node { elements } else { nil }
        }
        if arrays.count == values.count {
            let elements = arrays.flatMap { $0 }
            let (element, optionalElements) = elements.isEmpty
                ? (FieldType.string, false)
                : type(for: elements, suggestedName: Naming.singular(suggestedName))
            return (.array(element, optionalElements: optionalElements), hasNull)
        }

        if values.allSatisfy({ $0 == .integer || $0 == .double }) {
            return (values.contains(.double) ? .double : .int, hasNull)
        }
        return switch first {
        case .string: (.string, hasNull)
        case .integer: (.int, hasNull)
        case .double: (.double, hasNull)
        case .bool: (.bool, hasNull)
        default: (.unknown, true)
        }
    }

    /// Parents are appended before their children so the output reads top-down.
    mutating func makeStruct(from objects: [[JSONNode.Pair]], name: String, reserved: Bool = false) -> Int {
        let name = reserved ? name : uniqueName(name)
        let index = structs.count
        structs.append(StructDefinition(name: name))

        var keys: [String] = []
        var seen: Set<String> = []
        for pair in objects.flatMap({ $0 }) where seen.insert(pair.key).inserted {
            keys.append(pair.key)
        }

        var propertyNames: Set<String> = []
        var fields: [Field] = []
        for key in keys {
            let values = objects.compactMap { pairs in pairs.first { $0.key == key }?.value }
            let (type, isOptional) = type(for: values, suggestedName: Naming.typeName(key).nonEmpty ?? "Item")

            var property = Naming.propertyName(key)
            var suffix = 2
            while !propertyNames.insert(property).inserted {
                property = "\(Naming.propertyName(key))\(suffix)"
                suffix += 1
            }
            fields.append(Field(key: key, name: property, type: type, isOptional: isOptional || values.count < objects.count))
        }
        structs[index].fields = fields
        return index
    }

    func swiftType(_ type: FieldType) -> String {
        switch type {
        case .string, .unknown: "String"
        case .int: "Int"
        case .double: "Double"
        case .bool: "Bool"
        case .object(let index): structs[index].name
        case .array(let element, let optionalElements): "[\(swiftType(element))\(optionalElements ? "?" : "")]"
        }
    }

    func render() -> String {
        renderedStructs().joined(separator: "\n\n") + "\n"
    }

    func renderedStructs() -> [String] {
        structs.map { definition in
            guard !definition.fields.isEmpty else { return "struct \(definition.name): Codable {}" }
            var lines = ["struct \(definition.name): Codable {"]
            for field in definition.fields {
                lines.append("    let \(Naming.escaped(field.name)): \(swiftType(field.type))\(field.isOptional ? "?" : "")")
            }
            if definition.fields.contains(where: { $0.name != $0.key }) {
                lines.append("")
                lines.append("    enum CodingKeys: String, CodingKey {")
                for field in definition.fields {
                    let name = Naming.escaped(field.name)
                    lines.append(field.name == field.key ? "        case \(name)" : "        case \(name) = \"\(Naming.stringLiteral(field.key))\"")
                }
                lines.append("    }")
            }
            lines.append("}")
            return lines.joined(separator: "\n")
        }
    }

    private mutating func uniqueName(_ name: String) -> String {
        var candidate = Naming.reservedTypeNames.contains(name) ? "\(name)Model" : name
        let base = candidate
        var suffix = 2
        while usedNames.contains(candidate) {
            candidate = "\(base)\(suffix)"
            suffix += 1
        }
        usedNames.insert(candidate)
        return candidate
    }
}

enum Naming {
    static let reservedTypeNames: Set<String> = [
        "Any", "Array", "Bool", "Character", "Codable", "Data", "Date", "Decimal", "Decoder", "Dictionary",
        "Double", "Encoder", "Error", "Int", "Locale", "Optional", "Protocol", "Result", "Self", "Set",
        "String", "Type", "URL", "UUID",
    ]

    private static let keywords: Set<String> = [
        "any", "as", "associatedtype", "break", "case", "catch", "class", "continue", "default", "defer",
        "deinit", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for", "func",
        "guard", "if", "import", "in", "init", "inout", "internal", "is", "let", "nil", "open", "operator",
        "private", "protocol", "public", "repeat", "rethrows", "return", "self", "Self", "some", "static",
        "struct", "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "var",
        "where", "while",
    ]

    private static func words(_ key: String) -> [Substring] {
        key.split { !$0.isLetter && !$0.isNumber }
    }

    static func typeName(_ key: String) -> String {
        let name = words(key).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        guard let first = name.first else { return "" }
        return first.isNumber ? "Type\(name)" : name
    }

    static func propertyName(_ key: String) -> String {
        let parts = words(key)
        guard let head = parts.first else { return "value" }
        let first = head == head.uppercased() ? head.lowercased() : head.prefix(1).lowercased() + head.dropFirst()
        let name = first + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return name.first?.isNumber == true ? "_\(name)" : name
    }

    static func singular(_ name: String) -> String {
        for (suffix, replacement) in [("ies", "y"), ("sses", "ss"), ("xes", "x"), ("ches", "ch"), ("shes", "sh")]
        where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count)) + replacement
        }
        if name.hasSuffix("s"), !name.hasSuffix("ss") {
            return String(name.dropLast())
        }
        return "\(name)Item"
    }

    static func escaped(_ name: String) -> String {
        keywords.contains(name) ? "`\(name)`" : name
    }

    static func stringLiteral(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
