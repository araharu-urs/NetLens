//
//  BodyRenderer.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import UIKit

/// The attributed text is built once off the main thread and never mutated afterwards.
struct RenderedBody: @unchecked Sendable {
    enum Kind: Sendable {
        case json
        case form
        case text
        case binary
    }

    let kind: Kind
    let text: NSAttributedString
}

enum BodyRenderer {
    @concurrent
    static func render(_ data: Data, contentType: String?) async -> RenderedBody {
        make(data, contentType: contentType)
    }

    static func make(_ data: Data, contentType: String?) -> RenderedBody {
        let type = contentType?.lowercased() ?? ""
        let string = String(data: data, encoding: .utf8)

        if string != nil, type.contains("json") || data.looksLikeJSON, data.isValidJSON {
            let output = JSONHighlighter.format(data)
            return RenderedBody(kind: .json, text: highlighted(output))
        }
        if let string, type.contains("x-www-form-urlencoded") {
            return RenderedBody(kind: .form, text: plain(formLines(string)))
        }
        if let string {
            return RenderedBody(kind: .text, text: plain(string))
        }
        let size = data.count.formatted(.byteCount(style: .file, spellsOutZero: false))
        return RenderedBody(kind: .binary, text: plain("Binary data (\(size))"))
    }

    static func formLines(_ body: String) -> String {
        var components = URLComponents()
        components.percentEncodedQuery = body.replacingOccurrences(of: "+", with: "%20")
        guard let items = components.queryItems else { return body }
        return items.map { "\($0.name) = \($0.value ?? "")" }.joined(separator: "\n")
    }

    private static let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    static func plain(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: UIColor.label])
    }

    private static func highlighted(_ output: JSONHighlighter.Output) -> NSAttributedString {
        let text = NSMutableAttributedString(string: output.text, attributes: [.font: font, .foregroundColor: UIColor.label])
        for (range, token) in output.tokens {
            let color: UIColor = switch token {
            case .key: NetLensTheme.JSON.key
            case .string: NetLensTheme.JSON.string
            case .number: NetLensTheme.JSON.number
            case .literal: NetLensTheme.JSON.literal
            }
            text.addAttribute(.foregroundColor, value: color, range: range)
        }
        return text
    }
}

/// Pretty-prints already validated UTF-8 JSON in a single pass, keeping the original key order.
enum JSONHighlighter {
    enum Token: Equatable {
        case key
        case string
        case number
        case literal
    }

    struct Output {
        var text: String
        var tokens: [(range: NSRange, token: Token)]
    }

    static func format(_ data: Data) -> Output {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        var utf16Length = 0
        var tokens: [(range: NSRange, token: Token)] = []
        var containers: [UInt8] = []
        var expectsKey = false
        var index = 0

        func append(_ byte: UInt8) {
            out.append(byte)
            if byte & 0xC0 != 0x80 {
                utf16Length += byte >= 0xF0 ? 2 : 1
            }
        }

        func newline() {
            append(0x0A)
            for _ in 0..<(containers.count * 2) {
                append(0x20)
            }
        }

        func isDelimiter(_ byte: UInt8) -> Bool {
            byte.isJSONWhitespace || ",:{}[]\"".utf8.contains(byte)
        }

        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case _ where byte.isJSONWhitespace:
                index += 1

            case UInt8(ascii: "\""):
                let start = utf16Length
                append(byte)
                index += 1
                var escaped = false
                while index < bytes.count {
                    let character = bytes[index]
                    append(character)
                    index += 1
                    if escaped {
                        escaped = false
                    } else if character == UInt8(ascii: "\\") {
                        escaped = true
                    } else if character == UInt8(ascii: "\"") {
                        break
                    }
                }
                tokens.append((NSRange(location: start, length: utf16Length - start), expectsKey ? .key : .string))
                expectsKey = false

            case UInt8(ascii: "{"), UInt8(ascii: "["):
                append(byte)
                index += 1
                let closing = byte == UInt8(ascii: "{") ? UInt8(ascii: "}") : UInt8(ascii: "]")
                var next = index
                while next < bytes.count, bytes[next].isJSONWhitespace {
                    next += 1
                }
                if next < bytes.count, bytes[next] == closing {
                    append(closing)
                    index = next + 1
                    expectsKey = false
                } else {
                    containers.append(byte)
                    newline()
                    expectsKey = byte == UInt8(ascii: "{")
                }

            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                _ = containers.popLast()
                newline()
                append(byte)
                index += 1

            case UInt8(ascii: ","):
                append(byte)
                index += 1
                newline()
                expectsKey = containers.last == UInt8(ascii: "{")

            case UInt8(ascii: ":"):
                append(byte)
                append(0x20)
                index += 1

            default:
                let start = utf16Length
                let isNumber = byte == UInt8(ascii: "-") || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                while index < bytes.count, !isDelimiter(bytes[index]) {
                    append(bytes[index])
                    index += 1
                }
                tokens.append((NSRange(location: start, length: utf16Length - start), isNumber ? .number : .literal))
            }
        }

        return Output(text: String(decoding: out, as: UTF8.self), tokens: tokens)
    }
}
