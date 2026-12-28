//
//  ExportAndAnalysisTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation
import Testing
@testable import NetLens

private func transaction(
    _ url: String = "https://api.netlens.test/users",
    method: String = "GET",
    headers: [String: String] = [:],
    body: Data? = nil,
    start: Date = Date(timeIntervalSince1970: 1_000)
) -> HTTPTransaction {
    var request = URLRequest(url: URL(string: url)!)
    request.httpMethod = method
    request.allHTTPHeaderFields = headers
    return HTTPTransaction(startDate: start, request: .init(request, body: body))
}

struct TrafficAnalysisTests {
    @Test func flagsIdenticalRequestsWithinHalfASecond() {
        let original = transaction(body: Data("a".utf8))
        let repeated = transaction(body: Data("a".utf8), start: original.startDate.addingTimeInterval(0.2))
        let late = transaction(body: Data("a".utf8), start: original.startDate.addingTimeInterval(0.6))
        let otherBody = transaction(body: Data("b".utf8), start: original.startDate.addingTimeInterval(0.1))
        let otherMethod = transaction(method: "POST", body: Data("a".utf8), start: original.startDate.addingTimeInterval(0.1))

        let duplicate = TrafficAnalysis.duplicate(of: repeated, in: [original])
        #expect(duplicate?.originalID == original.id)
        #expect(abs((duplicate?.interval ?? 0) - 0.2) < 0.001)
        #expect(TrafficAnalysis.duplicate(of: late, in: [original]) == nil)
        #expect(TrafficAnalysis.duplicate(of: otherBody, in: [original]) == nil)
        #expect(TrafficAnalysis.duplicate(of: otherMethod, in: [original]) == nil)
    }

    @Test func storeMarksTheSecondRequest() async throws {
        let store = NetworkStore()
        let first = transaction()
        await store.insert(first)
        await store.insert(transaction(start: first.startDate.addingTimeInterval(0.1)))

        let stored = await store.transactions
        #expect(stored[0].duplicate?.originalID == first.id)
        #expect(stored[1].duplicate == nil)
    }

    @Test(arguments: [
        (#"{"operationName":"GetUser","query":"query GetUser { user { id } }"}"#, "GetUser"),
        (#"{"query":"mutation AddUser($name: String) { addUser(name: $name) { id } }"}"#, "AddUser"),
        (#"{"query":"{ viewer { id } }"}"#, "Anonymous operation"),
        (#"[{"operationName":"A","query":"query A { a }"},{"query":"query B { b }"}]"#, "A, B"),
        (#"{"name":"not graphql"}"#, nil),
    ])
    func readsGraphQLOperationNames(body: String, expected: String?) {
        let request = transaction(method: "POST", body: Data(body.utf8)).request
        #expect(TrafficAnalysis.graphQLOperation(of: request) == expected)
    }

    @Test func readsGraphQLOperationFromGETQuery() {
        let request = transaction("https://api.netlens.test/graphql?operationName=Feed&query=query%20Feed%20%7B%20a%20%7D").request
        #expect(TrafficAnalysis.graphQLOperation(of: request) == "Feed")
    }
}

struct HARExporterTests {
    private func export(_ transactions: [HTTPTransaction], redacted: Bool = true) throws -> [String: Any] {
        let data = try HARExporter.document(
            for: transactions,
            sensitiveHeaders: NetLensConfiguration.defaultSensitiveHeaders,
            redactsSensitiveHeaders: redacted
        )
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["log"] as? [String: Any])
    }

    private func entries(_ log: [String: Any]) throws -> [[String: Any]] {
        try #require(log["entries"] as? [[String: Any]])
    }

    @Test func writesHAR12EntriesInChronologicalOrder() throws {
        var newer = transaction("https://api.netlens.test/b?page=2", start: Date(timeIntervalSince1970: 2_000))
        newer.response = .stub(status: 404, body: Data(#"{"error":true}"#.utf8))
        newer.endDate = newer.startDate.addingTimeInterval(0.25)
        let older = transaction(
            "https://api.netlens.test/a",
            method: "POST",
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"name":"Ana"}"#.utf8)
        )

        let log = try export([newer, older])
        #expect(log["version"] as? String == "1.2")

        let entries = try entries(log)
        let urls = entries.compactMap { ($0["request"] as? [String: Any])?["url"] as? String }
        #expect(urls == ["https://api.netlens.test/a", "https://api.netlens.test/b?page=2"])

        let post = try #require(entries[0]["request"] as? [String: Any])
        #expect((post["postData"] as? [String: Any])?["text"] as? String == #"{"name":"Ana"}"#)
        #expect(entries[0]["comment"] as? String == "Still pending when exported.")

        let get = try #require(entries[1]["request"] as? [String: Any])
        #expect((get["queryString"] as? [[String: String]]) == [["name": "page", "value": "2"]])
        let response = try #require(entries[1]["response"] as? [String: Any])
        #expect(response["status"] as? Int == 404)
        #expect((response["content"] as? [String: Any])?["text"] as? String == #"{"error":true}"#)
        #expect(entries[1]["time"] as? Double == 250)
        #expect(entries[1]["startedDateTime"] as? String == "1970-01-01T00:33:20.000Z")
    }

    @Test func masksSensitiveHeadersUnlessAsked() throws {
        let request = transaction(headers: ["Authorization": "Bearer secret", "Accept": "*/*"])

        let header = { (log: [String: Any]) throws -> String? in
            let headers = try #require((self.entries(log)[0]["request"] as? [String: Any])?["headers"] as? [[String: String]])
            return headers.first { $0["name"] == "Authorization" }?["value"]
        }
        #expect(try header(export([request])) == HeaderRedaction.mask)
        #expect(try header(export([request], redacted: false)) == "Bearer secret")
    }

    @Test func encodesBinaryBodiesAsBase64() throws {
        var image = transaction()
        image.response = .stub(status: 200, body: Data([0xFF, 0xD8, 0xFF]))
        image.endDate = image.startDate

        let content = try #require(((entries(export([image]))[0]["response"] as? [String: Any])?["content"]) as? [String: Any])
        #expect(content["encoding"] as? String == "base64")
        #expect(content["text"] as? String == "/9j/")
    }
}

struct PostmanExporterTests {
    private func export(_ transactions: [HTTPTransaction], redacted: Bool = true) throws -> [String: Any] {
        let data = try PostmanExporter.document(
            for: transactions,
            sensitiveHeaders: NetLensConfiguration.defaultSensitiveHeaders,
            redactsSensitiveHeaders: redacted
        )
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func folders(_ collection: [String: Any]) throws -> [[String: Any]] {
        try #require(collection["item"] as? [[String: Any]])
    }

    private func items(_ folder: [String: Any]) throws -> [[String: Any]] {
        try #require(folder["item"] as? [[String: Any]])
    }

    private func rawURL(_ item: [String: Any]) -> String? {
        ((item["request"] as? [String: Any])?["url"] as? [String: Any])?["raw"] as? String
    }

    private func variables(_ collection: [String: Any]) -> [String: String] {
        let list = collection["variable"] as? [[String: Any]] ?? []
        return Dictionary(uniqueKeysWithValues: list.compactMap { variable in
            (variable["key"] as? String).map { ($0, variable["value"] as? String ?? "") }
        })
    }

    @Test func collapsesRepeatedCallsIntoOneRequestPerEndpoint() throws {
        let base = "https://rickandmortyapi.com/api/character"
        var first = transaction("\(base)?page=1", start: Date(timeIntervalSince1970: 1_000))
        first.response = .stub(status: 200, body: Data(#"{"page":1}"#.utf8))
        var second = transaction("\(base)?page=2", start: Date(timeIntervalSince1970: 2_000))
        second.response = .stub(status: 200, body: Data(#"{"page":2}"#.utf8))
        second.endDate = second.startDate.addingTimeInterval(0.1)
        let byName = transaction("\(base)?name=rick", start: Date(timeIntervalSince1970: 1_500))
        let detail = transaction("\(base)/1", start: Date(timeIntervalSince1970: 1_100))
        let post = transaction(base, method: "POST", start: Date(timeIntervalSince1970: 1_200))

        let collection = try export([second, first, byName, detail, post, detail])
        let info = try #require(collection["info"] as? [String: Any])
        #expect(info["schema"] as? String == PostmanExporter.schema)

        let folders = try folders(collection)
        #expect(folders.count == 1)
        #expect(folders[0]["name"] as? String == "rickandmortyapi.com")

        let items = try items(folders[0])
        #expect(items.compactMap(rawURL) == [
            "{{baseUrl}}/api/character?page=2",
            "{{baseUrl}}/api/character/1",
            "{{baseUrl}}/api/character",
            "{{baseUrl}}/api/character?name=rick",
        ])
        #expect(items[0]["name"] as? String == "GET /api/character")
        #expect(items[0]["description"] as? String == "Called 2 times; this is the most recent call.")

        let example = try #require((items[0]["response"] as? [[String: Any]])?.first)
        #expect(example["code"] as? Int == 200)
        #expect(example["body"] as? String == #"{"page":2}"#)
        #expect(variables(collection) == ["baseUrl": "https://rickandmortyapi.com"])
    }

    @Test func keepsGraphQLOperationsApart() throws {
        var feed = transaction("https://api.netlens.test/graphql", method: "POST", body: Data(#"{"operationName":"Feed"}"#.utf8))
        feed.graphQLOperation = "Feed"
        var user = transaction("https://api.netlens.test/graphql", method: "POST", body: Data(#"{"operationName":"User"}"#.utf8))
        user.graphQLOperation = "User"

        let items = try items(try folders(try export([feed, user, feed]))[0])
        #expect(items.compactMap { $0["name"] as? String } == ["Feed", "User"])
    }

    @Test func groupsHostsIntoFoldersWithTheirOwnBaseURL() throws {
        let collection = try export([
            transaction("https://api.netlens.test/users"),
            transaction("http://localhost:8080/health"),
        ])

        let folders = try folders(collection)
        #expect(folders.compactMap { $0["name"] as? String } == ["api.netlens.test", "localhost"])
        #expect(rawURL(try items(folders[1])[0]) == "{{baseUrl_localhost}}/health")
        #expect(variables(collection) == [
            "baseUrl_api_netlens_test": "https://api.netlens.test",
            "baseUrl_localhost": "http://localhost:8080",
        ])
    }

    @Test func turnsSensitiveHeadersIntoVariablesUnlessSecretsAreIncluded() throws {
        let call = transaction(headers: ["Authorization": "Bearer abc", "Accept": "application/json", "Content-Length": "0"])

        func headers(_ collection: [String: Any]) throws -> [String: String] {
            let request = try #require(try items(try folders(collection)[0])[0]["request"] as? [String: Any])
            let list = try #require(request["header"] as? [[String: Any]])
            return Dictionary(uniqueKeysWithValues: list.map { ($0["key"] as? String ?? "", $0["value"] as? String ?? "") })
        }

        let redacted = try export([call])
        #expect(try headers(redacted) == ["Accept": "application/json", "Authorization": "{{Authorization}}"])
        #expect(variables(redacted)["Authorization"] == "")

        let raw = try export([call], redacted: false)
        #expect(try headers(raw)["Authorization"] == "Bearer abc")
        #expect(variables(raw)["Authorization"] == nil)
    }
}

struct CodableGeneratorTests {
    @Test func generatesNestedStructsWithOptionalsAndCodingKeys() throws {
        let json = #"""
        {"id":1,"user_name":"Ana","score":9.5,"active":true,"address":{"zip_code":"01000","city":null},
         "tags":["a"],"friends":[{"id":2,"nickname":"Bo"},{"id":3}],"default":"x"}
        """#

        let code = try CodableGenerator.generate(from: Data(json.utf8))
        #expect(code == """
        struct Response: Codable {
            let id: Int
            let userName: String
            let score: Double
            let active: Bool
            let address: Address
            let tags: [String]
            let friends: [Friend]
            let `default`: String

            enum CodingKeys: String, CodingKey {
                case id
                case userName = "user_name"
                case score
                case active
                case address
                case tags
                case friends
                case `default`
            }
        }

        struct Address: Codable {
            let zipCode: String
            let city: String?

            enum CodingKeys: String, CodingKey {
                case zipCode = "zip_code"
                case city
            }
        }

        struct Friend: Codable {
            let id: Int
            let nickname: String?
        }

        """)
    }

    @Test func rootArraysBecomeATypeAlias() throws {
        let code = try CodableGenerator.generate(from: Data(#"[{"value":1},{"value":2.5}]"#.utf8), rootName: "prices")
        #expect(code == """
        typealias Prices = [Price]

        struct Price: Codable {
            let value: Double
        }

        """)
    }

    @Test func avoidsShadowingFoundationTypes() throws {
        let code = try CodableGenerator.generate(from: Data(#"{"data":{"ID":7}}"#.utf8))
        #expect(code.contains("let data: DataModel"))
        #expect(code.contains("struct DataModel: Codable"))
        #expect(code.contains(#"case id = "ID""#))
    }

    @Test func emptyObjectsBecomeEmptyStructs() throws {
        let code = try CodableGenerator.generate(from: Data(#"{"args":{}}"#.utf8))
        #expect(code.hasSuffix("struct Args: Codable {}\n"))
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: CodableGenerator.GenerationError.self) {
            try CodableGenerator.generate(from: Data(#"{"a":}"#.utf8))
        }
    }

    @Test func orderedParserKeepsKeysAndNumberKinds() {
        let node = OrderedJSONParser.parse(Data(#"{"b":1,"a":1.0,"c":"é"}"#.utf8))
        #expect(node == .object([
            .init(key: "b", value: .integer),
            .init(key: "a", value: .double),
            .init(key: "c", value: .string),
        ]))
    }
}

struct MockImportTests {
    private let match = URLMatch(kind: .contains, pattern: "/users")

    @Test func addsNewRulesAndReplacesSameID() async throws {
        let engine = MockRuleEngine(repository: nil)
        var existing = MockRule(name: "old", kind: .mock, match: match)
        await engine.upsert(existing)

        existing.name = "imported"
        let new = MockRule(name: "new", kind: .breakpoint(phase: .request), match: match)
        let file = try MockRuleRepository.encode([existing, new])
        let result = await engine.importRules(try MockRuleRepository.decode(file))

        #expect(result.added == 1)
        #expect(result.updated == 1)
        #expect(await engine.allRules.map(\.name) == ["imported", "new"])
    }

    @Test func countsARepeatedIDOnce() async throws {
        let engine = MockRuleEngine(repository: nil)
        var rule = MockRule(name: "first", kind: .mock, match: match)
        let first = rule
        rule.name = "second"
        let result = await engine.importRules([first, rule])

        #expect(result.added == 1)
        #expect(result.updated == 0)
        #expect(await engine.allRules.map(\.name) == ["second"])
    }

    @Test func rejectsNewerSchemaVersions() {
        #expect(throws: MockRuleRepository.FileError.self) {
            try MockRuleRepository.decode(Data(#"{"schemaVersion":2,"rules":[]}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try MockRuleRepository.decode(Data(#"{"rules":"nope"}"#.utf8))
        }
    }
}
