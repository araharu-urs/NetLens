//
//  PostmanExporter.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 30/12/26.
//

import Foundation

/// Postman Collection v2.1 with one request per endpoint, so repeated calls collapse into one item (ADR-031).
enum PostmanExporter {
    /// Calls with the same key are the same endpoint: query values and repeats do not add items.
    struct EndpointKey: Hashable {
        let method: String
        let origin: String
        let path: String
        let queryNames: [String]
        let operation: String?

        init?(_ transaction: HTTPTransaction) {
            guard let url = transaction.request.url, let origin = PostmanExporter.origin(of: url) else { return nil }
            method = transaction.request.method.rawValue
            self.origin = origin.lowercased()
            path = url.path(percentEncoded: true)
            queryNames = Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []).sorted()
            operation = transaction.graphQLOperation
        }
    }

    static let schema = "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"

    static func document(
        for transactions: [HTTPTransaction],
        named name: String = "NetLens",
        sensitiveHeaders: Set<String>,
        redactsSensitiveHeaders: Bool = true
    ) throws -> Data {
        var order: [EndpointKey] = []
        var latest: [EndpointKey: HTTPTransaction] = [:]
        var calls: [EndpointKey: Int] = [:]
        for transaction in transactions.sorted(by: { $0.startDate < $1.startDate }) {
            guard let key = EndpointKey(transaction) else { continue }
            if latest[key] == nil { order.append(key) }
            latest[key] = transaction
            calls[key, default: 0] += 1
        }

        var origins: [String] = []
        for key in order where !origins.contains(key.origin) {
            origins.append(key.origin)
        }
        let baseVariables = Dictionary(uniqueKeysWithValues: origins.map { origin in
            (origin, origins.count == 1 ? "baseUrl" : "baseUrl_" + variableName(URL(string: origin)?.host() ?? origin))
        })

        var builder = ItemBuilder(sensitiveHeaders: sensitiveHeaders, redacts: redactsSensitiveHeaders)
        let folders = origins.map { origin in
            Folder(
                name: URL(string: origin)?.host() ?? origin,
                item: order.filter { $0.origin == origin }.compactMap { key in
                    latest[key].map { builder.item(for: $0, calls: calls[key] ?? 1, baseVariable: baseVariables[origin] ?? "baseUrl") }
                }
            )
        }

        let variables = origins.map { Variable(key: baseVariables[$0] ?? "baseUrl", value: $0) }
            + builder.secretVariables.map { Variable(key: $0, value: "") }
        let collection = Collection(
            info: Info(
                _postman_id: UUID().uuidString.lowercased(),
                name: name,
                description: "Exported by NetLens. Each endpoint appears once, with its most recent call.",
                schema: schema
            ),
            item: folders,
            variable: variables
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(collection)
    }

    static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme, let host = url.host() else { return nil }
        return url.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    /// Postman variable names that need no escaping: `api.example.com` → `api_example_com`.
    static func variableName(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" })
    }
}

private struct ItemBuilder {
    let sensitiveHeaders: Set<String>
    let redacts: Bool
    private(set) var secretVariables: [String] = []

    init(sensitiveHeaders: Set<String>, redacts: Bool) {
        self.sensitiveHeaders = sensitiveHeaders
        self.redacts = redacts
    }

    mutating func item(for transaction: HTTPTransaction, calls: Int, baseVariable: String) -> Item {
        let request = request(for: transaction.request, baseVariable: baseVariable)
        let notes = notes(for: transaction, calls: calls)
        return Item(
            name: transaction.graphQLOperation ?? "\(transaction.request.method.rawValue) \(transaction.request.url?.path(percentEncoded: false) ?? "/")",
            request: request,
            response: transaction.response.map { [example(for: $0, originalRequest: request)] } ?? [],
            description: notes.isEmpty ? nil : notes.joined(separator: "\n")
        )
    }

    private mutating func request(for request: HTTPTransaction.Request, baseVariable: String) -> Request {
        let headers = request.headers.sortedByName
            .filter { $0.key.caseInsensitiveCompare("Content-Length") != .orderedSame }
            .map { name, value in
                guard redacts, HeaderRedaction.isSensitive(name, in: sensitiveHeaders) else { return Header(key: name, value: value) }
                let variable = PostmanExporter.variableName(name)
                if !secretVariables.contains(variable) { secretVariables.append(variable) }
                return Header(key: name, value: "{{\(variable)}}")
            }

        var body: Body?
        if let data = request.body.data, !data.isEmpty, let text = String(data: data, encoding: .utf8) {
            let isJSON = request.headers.header(named: "Content-Type")?.lowercased().contains("json") == true
            body = Body(raw: text, options: isJSON ? .init(raw: .init(language: "json")) : nil)
        }

        return Request(method: request.method.rawValue, header: headers, body: body, url: url(for: request.url, baseVariable: baseVariable))
    }

    private func url(for url: URL?, baseVariable: String) -> RequestURL {
        guard let url else { return RequestURL(raw: "", host: [], path: [], query: nil) }
        let base = "{{\(baseVariable)}}"
        let path = url.path(percentEncoded: true)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map {
            QueryParameter(key: $0.name, value: $0.value)
        }
        return RequestURL(
            raw: base + path + (url.query(percentEncoded: true).map { "?\($0)" } ?? ""),
            host: [base],
            path: path.split(separator: "/", omittingEmptySubsequences: true).map(String.init),
            query: query
        )
    }

    private func example(for response: HTTPTransaction.Response, originalRequest: Request) -> Example {
        let contentType = response.headers.header(named: "Content-Type")?.lowercased() ?? ""
        let language = ["json", "html", "xml"].first { contentType.contains($0) } ?? "text"
        return Example(
            name: "\(response.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: response.statusCode).capitalized)",
            originalRequest: originalRequest,
            status: HTTPURLResponse.localizedString(forStatusCode: response.statusCode).capitalized,
            code: response.statusCode,
            _postman_previewlanguage: language,
            header: HeaderRedaction.exported(response.headers, sensitiveHeaders: sensitiveHeaders, redacting: redacts)
                .map { Header(key: $0.name, value: $0.value) },
            body: response.body.data.flatMap { String(data: $0, encoding: .utf8) }
        )
    }

    private func notes(for transaction: HTTPTransaction, calls: Int) -> [String] {
        var notes: [String] = []
        if calls > 1 { notes.append("Called \(calls) times; this is the most recent call.") }
        switch transaction.source {
        case .mock: notes.append("The example was served by a NetLens mock rule.")
        case .breakpoint: notes.append("The example was edited at a NetLens breakpoint.")
        case .network: break
        }
        if let error = transaction.errorDescription {
            notes.append("Failed: \(error)")
        } else if !transaction.isCompleted {
            notes.append("Still pending when exported.")
        }
        if transaction.response?.body.isTruncated == true {
            notes.append("Response body not stored by NetLens (above maxPayloadBytes).")
        }
        return notes
    }
}

private struct Collection: Encodable {
    let info: Info
    let item: [Folder]
    let variable: [Variable]
}

private struct Info: Encodable {
    let _postman_id: String
    let name: String
    let description: String
    let schema: String
}

private struct Variable: Encodable {
    let key: String
    let value: String
    let type = "string"
}

private struct Folder: Encodable {
    let name: String
    let item: [Item]
}

private struct Item: Encodable {
    let name: String
    let request: Request
    let response: [Example]
    let description: String?
}

private struct Request: Encodable {
    let method: String
    let header: [Header]
    let body: Body?
    let url: RequestURL
}

private struct Header: Encodable {
    let key: String
    let value: String
    let type = "text"
}

private struct Body: Encodable {
    struct Options: Encodable {
        struct Raw: Encodable {
            let language: String
        }

        let raw: Raw
    }

    let mode = "raw"
    let raw: String
    let options: Options?
}

private struct RequestURL: Encodable {
    let raw: String
    let host: [String]
    let path: [String]
    let query: [QueryParameter]?
}

private struct QueryParameter: Encodable {
    let key: String
    let value: String?
}

private struct Example: Encodable {
    let name: String
    let originalRequest: Request
    let status: String
    let code: Int
    let _postman_previewlanguage: String
    let header: [Header]
    let body: String?
}
