//
//  InspectorTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import Foundation
import Testing
@testable import NetLens

struct TransactionFilterTests {
    @Test func errorsIncludeHTTPAndTransportFailures() {
        var ok = HTTPTransaction.stub(path: "/ok")
        ok.response = .stub(status: 200)
        var notFound = HTTPTransaction.stub(path: "/missing")
        notFound.response = .stub(status: 404)
        var offline = HTTPTransaction.stub(path: "/offline")
        offline.errorDescription = "The Internet connection appears to be offline."
        offline.endDate = Date()
        let pending = HTTPTransaction.stub(path: "/pending")

        let errors = [ok, notFound, offline, pending].filter(TransactionFilter.errors.matches)
        #expect(errors.map(\.displayPath) == ["/missing", "/offline"])
    }

    @Test func mockedMatchesOnlyMockSource() {
        var mocked = HTTPTransaction.stub(path: "/mocked")
        mocked.source = .mock
        let network = HTTPTransaction.stub(path: "/network")

        #expect(TransactionFilter.mocked.matches(mocked))
        #expect(!TransactionFilter.mocked.matches(network))
        #expect(TransactionFilter.all.matches(network))
    }

    @Test func searchMatchesURLCaseInsensitively() {
        let transaction = HTTPTransaction.stub(path: "/v1/Users?page=2")

        #expect(transaction.matches(search: ""))
        #expect(transaction.matches(search: "users"))
        #expect(transaction.matches(search: "API.NETLENS"))
        #expect(!transaction.matches(search: "orders"))
    }
}

struct JSONHighlighterTests {
    @Test func prettyPrintsKeepingKeyOrder() {
        let json = Data(#"{"b":1,"a":[true,null,"x"],"e":{},"f":[]}"#.utf8)

        let output = JSONHighlighter.format(json)
        #expect(output.text == """
        {
          "b": 1,
          "a": [
            true,
            null,
            "x"
          ],
          "e": {},
          "f": []
        }
        """)
    }

    @Test func classifiesTokens() {
        let json = Data(#"{"name":"Rick \"C-137\"","age":70,"alive":true}"#.utf8)

        let output = JSONHighlighter.format(json)
        let text = output.text as NSString
        let tokens = output.tokens.map { (text.substring(with: $0.range), $0.token) }

        #expect(tokens.map(\.0) == [#""name""#, #""Rick \"C-137\"""#, #""age""#, "70", #""alive""#, "true"])
        #expect(tokens.map(\.1) == [.key, .string, .key, .number, .key, .literal])
    }

    @Test func rangesAccountForMultibyteCharacters() {
        let json = Data(#"{"emoji":"🚀 ñ","n":1}"#.utf8)

        let output = JSONHighlighter.format(json)
        let text = output.text as NSString
        #expect(output.tokens.map { text.substring(with: $0.range) } == [#""emoji""#, #""🚀 ñ""#, #""n""#, "1"])
    }
}

struct BodyRendererTests {
    @Test func detectsBodyKinds() {
        #expect(BodyRenderer.make(Data(#"{"a":1}"#.utf8), contentType: nil).kind == .json)
        #expect(BodyRenderer.make(Data(#"{"a":"#.utf8), contentType: "application/json").kind == .text)
        #expect(BodyRenderer.make(Data("a=1&b=two+words".utf8), contentType: "application/x-www-form-urlencoded").kind == .form)
        #expect(BodyRenderer.make(Data([0xFF, 0xD8, 0xFF]), contentType: "image/jpeg").kind == .binary)
    }

    @Test func formatsFormBodiesAsLines() {
        #expect(BodyRenderer.formLines("name=Rick%20Sanchez&dim=C-137&tag=a+b") == "name = Rick Sanchez\ndim = C-137\ntag = a b")
    }
}

struct CURLGeneratorTests {
    private func request(method: String = "GET", headers: [String: String] = [:], body: Data? = nil) -> HTTPTransaction.Request {
        var request = URLRequest(url: URL(string: "https://api.netlens.test/users?id=1")!)
        request.httpMethod = method
        request.allHTTPHeaderFields = headers
        return .init(request, body: body)
    }

    @Test func redactsSensitiveHeadersByDefault() {
        let command = CURLGenerator.command(
            for: request(headers: ["authorization": "Bearer secret", "Accept": "application/json"]),
            sensitiveHeaders: NetLensConfiguration.defaultSensitiveHeaders
        )

        #expect(command == """
        curl \\
          'https://api.netlens.test/users?id=1' \\
          -H 'Accept: application/json' \\
          -H 'Authorization: ••••••'
        """)
    }

    @Test func includesRawValuesOnlyWhenAsked() {
        let command = CURLGenerator.command(
            for: request(headers: ["Authorization": "Bearer secret"]),
            sensitiveHeaders: NetLensConfiguration.defaultSensitiveHeaders,
            redactsSensitiveHeaders: false
        )
        #expect(command.contains("-H 'Authorization: Bearer secret'"))
    }

    @Test func escapesSingleQuotesInBody() {
        let command = CURLGenerator.command(
            for: request(method: "POST", body: Data(#"{"name":"O'Brien"}"#.utf8)),
            sensitiveHeaders: []
        )

        #expect(command.contains("-X POST"))
        #expect(command.hasSuffix(#"--data-binary '{"name":"O'\''Brien"}'"#))
    }
}
