//
//  TrafficAnalysis.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation

enum TrafficAnalysis {
    static let duplicateWindow: TimeInterval = 0.5

    /// `recent` is ordered newest first, as the store keeps it.
    static func duplicate(of transaction: HTTPTransaction, in recent: some Sequence<HTTPTransaction>) -> HTTPTransaction.Duplicate? {
        for candidate in recent {
            let interval = transaction.startDate.timeIntervalSince(candidate.startDate)
            guard interval < duplicateWindow else { return nil }
            if interval >= 0, isSameRequest(candidate.request, transaction.request) {
                return HTTPTransaction.Duplicate(originalID: candidate.id, interval: interval)
            }
        }
        return nil
    }

    private static func isSameRequest(_ lhs: HTTPTransaction.Request, _ rhs: HTTPTransaction.Request) -> Bool {
        lhs.method == rhs.method
            && lhs.url == rhs.url
            && lhs.body.byteCount == rhs.body.byteCount
            && lhs.body.data == rhs.body.data
    }

    /// Reads `operationName`, falling back to the name in the query document, from JSON bodies or GET query items.
    static func graphQLOperation(of request: HTTPTransaction.Request) -> String? {
        if let data = request.body.data, !data.isEmpty {
            guard data.count <= 262_144,
                  let json = try? JSONSerialization.jsonObject(with: data)
            else { return nil }
            if let operation = json as? [String: Any] {
                return operationName(operation["operationName"] as? String, query: operation["query"] as? String)
            }
            if let batch = json as? [[String: Any]] {
                let names = batch.compactMap { operationName($0["operationName"] as? String, query: $0["query"] as? String) }
                return names.isEmpty ? nil : names.joined(separator: ", ")
            }
            return nil
        }

        guard let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        let value = { (name: String) in items.first { $0.name == name }?.value }
        return operationName(value("operationName"), query: value("query"))
    }

    private static func operationName(_ name: String?, query: String?) -> String? {
        if let name, !name.isEmpty {
            return name
        }
        guard let query else { return nil }
        let pattern = /^\s*(?:query|mutation|subscription)\s+([_A-Za-z][_0-9A-Za-z]*)/
        return query.firstMatch(of: pattern).map { String($0.1) } ?? (query.isEmpty ? nil : "Anonymous operation")
    }
}
