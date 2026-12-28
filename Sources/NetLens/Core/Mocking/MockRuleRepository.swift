//
//  MockRuleRepository.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation
import os

struct MockRuleRepository: Sendable {
    static let schemaVersion = 1

    static var `default`: MockRuleRepository {
        let directory = URL.applicationSupportDirectory.appending(path: "NetLens", directoryHint: .isDirectory)
        return MockRuleRepository(fileURL: directory.appending(path: "rules.json"))
    }

    let fileURL: URL

    var backupURL: URL {
        fileURL.deletingPathExtension().appendingPathExtension("backup.json")
    }

    enum FileError: Error, LocalizedError {
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                "This file uses schema version \(version), which is newer than this version of NetLens supports."
            }
        }
    }

    private struct RulesFile: Codable {
        var schemaVersion: Int
        var rules: [MockRule]
    }

    private static let logger = Logger(subsystem: "NetLens", category: "MockRuleRepository")

    /// An unreadable or newer file is moved aside instead of being overwritten by the next save.
    func load() -> [MockRule] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        do {
            return try Self.decode(data)
        } catch {
            Self.logger.error("Could not read \(fileURL.path, privacy: .public): \(error)")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.moveItem(at: fileURL, to: backupURL)
            return []
        }
    }

    func save(_ rules: [MockRule]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(rules).write(to: fileURL, options: .atomic)
    }

    /// The same format backs `rules.json` and exported `.netlens-mocks.json` files (ADR-003).
    static func encode(_ rules: [MockRule]) throws -> Data {
        try encoder.encode(RulesFile(schemaVersion: schemaVersion, rules: rules))
    }

    static func decode(_ data: Data) throws -> [MockRule] {
        let file = try decoder.decode(RulesFile.self, from: data)
        guard file.schemaVersion <= schemaVersion else {
            throw FileError.unsupportedVersion(file.schemaVersion)
        }
        return file.rules
    }

    /// Fractional seconds keep "most recently updated wins" stable across relaunches.
    private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(dateStyle))
        }
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try dateStyle.parse(decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }
}
