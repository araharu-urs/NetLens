//
//  HARExporter.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation

/// HAR 1.2 (http://www.softwareishard.com/blog/har-12-spec/); sensitive headers are masked unless asked otherwise.
enum HARExporter {
    static func document(
        for transactions: [HTTPTransaction],
        sensitiveHeaders: Set<String>,
        redactsSensitiveHeaders: Bool = true
    ) throws -> Data {
        let headers = { (headers: [String: String]) in
            HeaderRedaction.exported(headers, sensitiveHeaders: sensitiveHeaders, redacting: redactsSensitiveHeaders)
                .map { NameValue(name: $0.name, value: $0.value) }
        }

        let entries = transactions
            .sorted { $0.startDate < $1.startDate }
            .map { entry(for: $0, headers: headers) }
        let har = HAR(log: Log(version: "1.2", creator: Creator(name: "NetLens", version: "1.0"), entries: entries))

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(har)
    }

    private static func entry(for transaction: HTTPTransaction, headers: ([String: String]) -> [NameValue]) -> Entry {
        let request = transaction.request
        let time = transaction.duration.map { $0 * 1000 } ?? 0
        let queryString = request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
            .map { NameValue(name: $0.name, value: $0.value ?? "") } ?? []

        let requestContentType = request.headers.header(named: "Content-Type") ?? ""
        let postData = request.body.byteCount > 0
            ? PostData(mimeType: requestContentType, text: request.body.data.flatMap { String(data: $0, encoding: .utf8) } ?? "")
            : nil

        let response = transaction.response
        let responseHeaders = response?.headers ?? [:]
        let comments = Self.comments(for: transaction)

        return Entry(
            startedDateTime: transaction.startDate.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
            time: time,
            request: Request(
                method: request.method.rawValue,
                url: request.url?.absoluteString ?? "",
                headers: headers(request.headers),
                queryString: queryString,
                postData: postData,
                bodySize: request.body.byteCount
            ),
            response: Response(
                status: response?.statusCode ?? 0,
                statusText: response.map { HTTPURLResponse.localizedString(forStatusCode: $0.statusCode) } ?? "",
                headers: headers(responseHeaders),
                content: content(of: response),
                redirectURL: responseHeaders.header(named: "Location") ?? "",
                bodySize: response?.body.byteCount ?? -1
            ),
            timings: Timings(wait: time),
            comment: comments.isEmpty ? nil : comments.joined(separator: " ")
        )
    }

    private static func content(of response: HTTPTransaction.Response?) -> Content {
        var content = Content(
            size: response?.body.byteCount ?? 0,
            mimeType: response?.headers.header(named: "Content-Type") ?? ""
        )
        guard let body = response?.body else { return content }

        if body.isTruncated {
            content.comment = "Body not stored by NetLens (above maxPayloadBytes)."
        } else if let data = body.data, !data.isEmpty {
            if let text = String(data: data, encoding: .utf8) {
                content.text = text
            } else {
                content.text = data.base64EncodedString()
                content.encoding = "base64"
            }
        }
        return content
    }

    private static func comments(for transaction: HTTPTransaction) -> [String] {
        var comments: [String] = []
        switch transaction.source {
        case .mock: comments.append("Served by a NetLens mock rule.")
        case .breakpoint: comments.append("Edited at a NetLens breakpoint.")
        case .network: break
        }
        if let error = transaction.errorDescription {
            comments.append("Failed: \(error)")
        } else if !transaction.isCompleted {
            comments.append("Still pending when exported.")
        }
        return comments
    }
}

private struct HAR: Encodable {
    let log: Log
}

private struct Log: Encodable {
    let version: String
    let creator: Creator
    let entries: [Entry]
}

private struct Creator: Encodable {
    let name: String
    let version: String
}

private struct NameValue: Encodable {
    let name: String
    let value: String
}

private struct Entry: Encodable {
    let startedDateTime: String
    let time: Double
    let request: Request
    let response: Response
    let cache: [String: String] = [:]
    let timings: Timings
    let comment: String?
}

private struct Request: Encodable {
    let method: String
    let url: String
    let httpVersion = "HTTP/1.1"
    let cookies: [NameValue] = []
    let headers: [NameValue]
    let queryString: [NameValue]
    let postData: PostData?
    let headersSize = -1
    let bodySize: Int
}

private struct PostData: Encodable {
    let mimeType: String
    let text: String
}

private struct Response: Encodable {
    let status: Int
    let statusText: String
    let httpVersion = "HTTP/1.1"
    let cookies: [NameValue] = []
    let headers: [NameValue]
    let content: Content
    let redirectURL: String
    let headersSize = -1
    let bodySize: Int
}

private struct Content: Encodable {
    let size: Int
    let mimeType: String
    var text: String?
    var encoding: String?
    var comment: String?
}

private struct Timings: Encodable {
    let send: Double = 0
    let wait: Double
    let receive: Double = 0
}
