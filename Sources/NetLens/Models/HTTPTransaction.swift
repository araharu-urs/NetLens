//
//  HTTPTransaction.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation

public struct HTTPTransaction: Identifiable, Sendable {
    public enum Source: Sendable {
        case network
        case mock
        case breakpoint
    }

    /// An identical request (method, URL and body) started shortly before this one.
    public struct Duplicate: Sendable, Equatable {
        public let originalID: UUID
        public let interval: TimeInterval
    }

    public struct Body: Sendable {
        public let data: Data?
        public let byteCount: Int
        public let isTruncated: Bool

        init(data: Data?) {
            self.init(data: data, byteCount: data?.count ?? 0, isTruncated: false)
        }

        init(data: Data?, byteCount: Int, isTruncated: Bool) {
            self.data = data
            self.byteCount = byteCount
            self.isTruncated = isTruncated
        }

        func truncated(to limit: Int) -> Body {
            guard let data, data.count > limit else { return self }
            return Body(data: nil, byteCount: data.count, isTruncated: true)
        }
    }

    public struct Request: Sendable {
        public let url: URL?
        public let method: HTTPMethodType
        public let headers: [String: String]
        public internal(set) var body: Body

        init(_ request: URLRequest, body: Data?) {
            url = request.url
            method = HTTPMethodType(rawValue: request.httpMethod ?? "GET")
            headers = request.allHTTPHeaderFields ?? [:]
            self.body = Body(data: body)
        }
    }

    public struct Response: Sendable {
        public let statusCode: Int
        public let headers: [String: String]
        public internal(set) var body: Body

        init(_ response: HTTPURLResponse, body: Body) {
            statusCode = response.statusCode
            headers = Self.headers(of: response)
            self.body = body
        }

        static func headers(of response: HTTPURLResponse) -> [String: String] {
            response.allHeaderFields.reduce(into: [:]) { result, field in
                if let key = field.key as? String {
                    result[key] = "\(field.value)"
                }
            }
        }
    }

    public let id: UUID
    public let startDate: Date
    public internal(set) var request: Request
    public internal(set) var response: Response?
    public internal(set) var errorDescription: String?
    public internal(set) var endDate: Date?
    public internal(set) var source: Source
    public internal(set) var breakpointTimedOut: Bool
    public internal(set) var duplicate: Duplicate?
    public internal(set) var graphQLOperation: String?

    public var duration: TimeInterval? {
        endDate.map { $0.timeIntervalSince(startDate) }
    }

    public var isCompleted: Bool {
        endDate != nil
    }

    init(id: UUID = UUID(), startDate: Date = Date(), request: Request, source: Source = .network) {
        self.id = id
        self.startDate = startDate
        self.request = request
        self.source = source
        self.breakpointTimedOut = false
    }
}
