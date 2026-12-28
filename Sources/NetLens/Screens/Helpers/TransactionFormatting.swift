//
//  TransactionFormatting.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import SwiftUI

enum HeaderRedaction {
    static let mask = "••••••"

    static func isSensitive(_ name: String, in sensitiveHeaders: Set<String>) -> Bool {
        sensitiveHeaders.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Sorted by name, with sensitive values masked when `redacting` is on; used by every export.
    static func exported(
        _ headers: [String: String],
        sensitiveHeaders: Set<String>,
        redacting: Bool
    ) -> [(name: String, value: String)] {
        headers.sortedByName.map { name, value in
            (name, redacting && isSensitive(name, in: sensitiveHeaders) ? mask : value)
        }
    }
}

extension [String: String] {
    func header(named name: String) -> String? {
        first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var sortedByName: [(key: String, value: String)] {
        sorted { $0.key.lowercased() < $1.key.lowercased() }
    }
}

extension HTTPMethodType {
    var badgeColors: (fill: Color, text: Color) {
        switch self {
        case .get: (Color(hex: 0x1D5C8C), Color(hex: 0xD6EEFF))
        case .post: (Color(hex: 0x4A3CA3), Color(hex: 0xE6E0FF))
        case .put: (Color(hex: 0x8A4B12), Color(hex: 0xFFE3C7))
        case .patch: (Color(hex: 0x0F6B6B), Color(hex: 0xCFF5F2))
        case .delete: (Color(hex: 0x8E2620), Color(hex: 0xFFD9D5))
        default: (Color(hex: 0x3A4556), Color(hex: 0xDCE3EC))
        }
    }
}

extension HTTPTransaction.Source {
    var symbolName: String? {
        switch self {
        case .network: nil
        case .mock: "theatermasks.fill"
        case .breakpoint: "bolt.badge.a.fill"
        }
    }

    var tint: Color {
        self == .mock ? NetLensTheme.coralText : .orange
    }

    var summary: String {
        switch self {
        case .network: "Served by the network"
        case .mock: "Served by a mock rule, not the network"
        case .breakpoint: "Edited at a breakpoint"
        }
    }
}

extension HTTPTransaction {
    var displayPath: String {
        guard let url = request.url else { return "—" }
        let path = url.path(percentEncoded: false)
        let base = path.isEmpty || path == "/" ? (url.host() ?? "/") : path
        return url.query().map { "\(base)?\($0)" } ?? base
    }

    var statusText: String {
        if let response { return "\(response.statusCode)" }
        if errorDescription != nil { return "Error" }
        return isCompleted ? "—" : "Pending"
    }

    var statusDot: Color {
        if isFailure { return NetLensTheme.failureDot }
        return response.map { $0.statusCode < 300 ? NetLensTheme.successDot : NetLensTheme.accent } ?? NetLensTheme.accent
    }

    var durationText: String? {
        duration.map { "\(Int(($0 * 1000).rounded())) ms" }
    }

    var responseSizeText: String? {
        response.map { $0.body.byteCount.formatted(.byteCount(style: .file, spellsOutZero: false)) }
    }
}

struct MethodBadge: View {
    let method: HTTPMethodType

    var body: some View {
        let colors = method.badgeColors
        Text(method.rawValue)
            .font(.caption2.weight(.bold).monospaced())
            .foregroundStyle(colors.text)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .frame(minWidth: 48)
            .background(colors.fill, in: .rect(cornerRadius: 6))
    }
}

struct StatusPill: View {
    let transaction: HTTPTransaction

    var body: some View {
        let text = Text(transaction.statusText)
            .font(.caption2.weight(.bold).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 3)

        if transaction.isFailure {
            text.foregroundStyle(.white).background(NetLensTheme.failure, in: .rect(cornerRadius: 6))
        } else if let response = transaction.response, response.statusCode < 300 {
            text.foregroundStyle(.white).background(NetLensTheme.success, in: .rect(cornerRadius: 6))
        } else {
            text.foregroundStyle(NetLensTheme.accent)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(NetLensTheme.accent.opacity(0.7)) }
        }
    }
}
