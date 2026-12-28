//
//  CURLGenerator.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import Foundation

enum CURLGenerator {
    static func command(
        for request: HTTPTransaction.Request,
        sensitiveHeaders: Set<String>,
        redactsSensitiveHeaders: Bool = true
    ) -> String {
        var parts = ["curl"]
        switch request.method {
        case .get: break
        case .head: parts.append("--head")
        default: parts.append("-X \(request.method.rawValue)")
        }
        parts.append(quote(request.url?.absoluteString ?? ""))

        let headers = HeaderRedaction.exported(request.headers, sensitiveHeaders: sensitiveHeaders, redacting: redactsSensitiveHeaders)
        for (name, value) in headers {
            parts.append("-H \(quote("\(name): \(value)"))")
        }

        let body = request.body
        if let data = body.data, !data.isEmpty, let text = String(data: data, encoding: .utf8) {
            parts.append("--data-binary \(quote(text))")
        } else if body.byteCount > 0 {
            let size = body.byteCount.formatted(.byteCount(style: .file, spellsOutZero: false))
            parts.append("# body omitted: \(body.isTruncated ? "not stored" : "binary"), \(size)")
        }

        return parts.joined(separator: " \\\n  ")
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
