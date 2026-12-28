//
//  MockRule.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation

struct MockRule: Codable, Sendable, Hashable, Identifiable {
    enum Kind: Codable, Sendable, Hashable {
        case mock
        case breakpoint(phase: BreakpointPhase)
    }

    enum BreakpointPhase: String, Codable, Sendable, CaseIterable, Identifiable {
        case request
        case response
        case both

        var id: Self { self }

        var pausesRequest: Bool {
            self != .response
        }

        var pausesResponse: Bool {
            self != .request
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var match: URLMatch
    var method: HTTPMethodType?
    var isEnabled = true
    var response = MockResponse()
    /// `nil` uses `NetLensConfiguration.mockLatency`.
    var latency: TimeInterval?
    var updatedAt = Date()

    var breakpointPhase: BreakpointPhase? {
        guard case .breakpoint(let phase) = kind else { return nil }
        return phase
    }

    func matches(url: URL?, method: HTTPMethodType) -> Bool {
        guard let url, self.method == nil || self.method == method else { return false }
        return match.matches(url)
    }
}

struct MockResponse: Codable, Sendable, Hashable {
    var statusCode = 200
    var headers: [String: String] = ["Content-Type": "application/json"]
    var body = Data()

    private enum CodingKeys: String, CodingKey {
        case statusCode
        case headers
        case body
        case bodyBase64
    }

    init(statusCode: Int = 200, headers: [String: String] = ["Content-Type": "application/json"], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    /// Text bodies are stored as plain strings so rules files stay readable and diffable.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        statusCode = try container.decode(Int.self, forKey: .statusCode)
        headers = try container.decode([String: String].self, forKey: .headers)
        if let text = try container.decodeIfPresent(String.self, forKey: .body) {
            body = Data(text.utf8)
        } else {
            body = try container.decodeIfPresent(Data.self, forKey: .bodyBase64) ?? Data()
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(statusCode, forKey: .statusCode)
        try container.encode(headers, forKey: .headers)
        if let text = String(data: body, encoding: .utf8) {
            try container.encode(text, forKey: .body)
        } else {
            try container.encode(body, forKey: .bodyBase64)
        }
    }

    func httpResponse(for url: URL) -> HTTPURLResponse {
        .synthesized(url: url, statusCode: statusCode, headers: headers)
    }
}

/// Rules compare host + path, ignoring scheme and fragment (ADR-018), plus optional required query items (ADR-028).
struct URLMatch: Sendable, Hashable {
    enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case exact
        case contains
        case wildcard

        var id: Self { self }
    }

    /// Must be present in the request; extra query items are allowed and `*` in the value matches any text.
    struct QueryItem: Codable, Sendable, Hashable {
        var name: String
        var value: String
    }

    var kind: Kind
    var pattern: String
    var queryItems: [QueryItem] = []

    var displayPattern: String {
        guard !queryItems.isEmpty else { return pattern }
        return pattern + "?" + queryItems.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
    }

    func matches(_ url: URL) -> Bool {
        matchesPath(of: url) && matchesQuery(of: url)
    }

    private func matchesQuery(of url: URL) -> Bool {
        guard !queryItems.isEmpty else { return true }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return queryItems.allSatisfy { required in
            items.contains { $0.name == required.name && Self.glob(Substring(required.value), Substring($0.value ?? "")) }
        }
    }

    private func matchesPath(of url: URL) -> Bool {
        let target = Self.target(for: url)
        let pattern = Self.normalize(pattern)
        guard !pattern.isEmpty else { return false }

        switch kind {
        case .exact:
            return target == pattern
        case .contains:
            return target.localizedCaseInsensitiveContains(pattern)
        case .wildcard:
            let patternSegments = pattern.split(separator: "/", omittingEmptySubsequences: false)
            let targetSegments = target.split(separator: "/", omittingEmptySubsequences: false)
            guard patternSegments.count == targetSegments.count else { return false }
            return zip(patternSegments, targetSegments).allSatisfy(Self.glob)
        }
    }

    static func target(for url: URL) -> String {
        let host = url.host(percentEncoded: false) ?? ""
        let port = url.port.map { ":\($0)" } ?? ""
        return normalize(host + port + url.path(percentEncoded: false))
    }

    static func normalize(_ value: String) -> String {
        var value = Substring(value.trimmingCharacters(in: .whitespacesAndNewlines))
        if let scheme = value.range(of: "://") {
            value = value[scheme.upperBound...]
        }
        if let end = value.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            value = value[..<end]
        }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        let hostEnd = value.firstIndex(of: "/") ?? value.endIndex
        return value[..<hostEnd].lowercased() + value[hostEnd...]
    }

    /// `*` matches any run of characters inside a single segment.
    private static func glob(_ pattern: Substring, _ text: Substring) -> Bool {
        let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
        guard parts.count > 1, let first = parts.first, let last = parts.last else { return pattern == text }
        guard text.hasPrefix(first) else { return false }

        var rest = text.dropFirst(first.count)
        for part in parts.dropFirst().dropLast() where !part.isEmpty {
            guard let range = rest.range(of: part) else { return false }
            rest = rest[range.upperBound...]
        }
        return rest.hasSuffix(last)
    }
}

/// Rules saved before query items existed decode with none, so the file format stays at version 1.
extension URLMatch: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, pattern, queryItems
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        pattern = try container.decode(String.self, forKey: .pattern)
        queryItems = try container.decodeIfPresent([QueryItem].self, forKey: .queryItems) ?? []
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(pattern, forKey: .pattern)
        if !queryItems.isEmpty {
            try container.encode(queryItems, forKey: .queryItems)
        }
    }
}

extension HTTPURLResponse {
    /// Bodies handed to the client are already decoded, so length and encoding headers would lie.
    static func withoutEncodingHeaders(_ headers: [String: String]) -> [String: String] {
        let dropped: Set<String> = ["content-length", "content-encoding", "transfer-encoding"]
        return headers.filter { !dropped.contains($0.key.lowercased()) }
    }

    static func synthesized(url: URL, statusCode: Int, headers: [String: String]) -> HTTPURLResponse {
        let headers = withoutEncodingHeaders(headers)
        return HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers)
            ?? HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
    }
}
