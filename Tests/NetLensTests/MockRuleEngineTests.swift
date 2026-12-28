//
//  MockRuleEngineTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation
import Testing
@testable import NetLens

struct URLMatchTests {
    private let url = URL(string: "https://API.netlens.test/v1/users/42/posts?page=2#top")!

    @Test func exactIgnoresSchemeQueryAndTrailingSlash() {
        #expect(URLMatch(kind: .exact, pattern: "api.netlens.test/v1/users/42/posts").matches(url))
        #expect(URLMatch(kind: .exact, pattern: "http://api.netlens.test/v1/users/42/posts/?page=9").matches(url))
        #expect(!URLMatch(kind: .exact, pattern: "api.netlens.test/v1/users/42").matches(url))
    }

    @Test func containsIsCaseInsensitive() {
        #expect(URLMatch(kind: .contains, pattern: "/USERS/42").matches(url))
        #expect(!URLMatch(kind: .contains, pattern: "page=2").matches(url))
    }

    @Test func wildcardMatchesWithinOneSegment() {
        #expect(URLMatch(kind: .wildcard, pattern: "api.netlens.test/v1/users/*/posts").matches(url))
        #expect(URLMatch(kind: .wildcard, pattern: "*.netlens.test/v*/users/4*/posts").matches(url))
        #expect(!URLMatch(kind: .wildcard, pattern: "api.netlens.test/v1/*/posts").matches(url))
        #expect(!URLMatch(kind: .wildcard, pattern: "api.netlens.test/v1/users/*").matches(url))
    }

    @Test func emptyPatternNeverMatches() {
        #expect(!URLMatch(kind: .contains, pattern: "  ").matches(url))
    }

    @Test func requiredQueryItemsMustBePresent() {
        let page = { (value: String) in
            URLMatch(kind: .contains, pattern: "/posts", queryItems: [.init(name: "page", value: value)])
        }
        #expect(page("2").matches(url))
        #expect(page("*").matches(url))
        #expect(!page("3").matches(url))
        #expect(!URLMatch(kind: .contains, pattern: "/posts", queryItems: [.init(name: "sort", value: "*")]).matches(url))
    }

    @Test func queryItemsAreOptionalInSavedRules() throws {
        let legacy = try JSONDecoder().decode(URLMatch.self, from: Data(#"{"kind":"exact","pattern":"api.netlens.test"}"#.utf8))
        #expect(legacy.queryItems.isEmpty)

        let match = URLMatch(kind: .exact, pattern: "api.netlens.test", queryItems: [.init(name: "page", value: "2")])
        #expect(try JSONDecoder().decode(URLMatch.self, from: JSONEncoder().encode(match)) == match)
        #expect(!String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self).contains("queryItems"))
    }
}

struct MockRuleSelectionTests {
    private let url = URL(string: "https://api.netlens.test/users")!
    private let match = URLMatch(kind: .contains, pattern: "/users")

    @Test func mocksWinOverNewerBreakpoints() {
        let mock = MockRule(name: "mock", kind: .mock, match: match, updatedAt: Date(timeIntervalSince1970: 1))
        let breakpoint = MockRule(name: "bp", kind: .breakpoint(phase: .both), match: match, updatedAt: Date(timeIntervalSince1970: 2))

        #expect(MockRuleEngine.select(from: [breakpoint, mock], url: url, method: .get)?.name == "mock")
    }

    @Test func mostRecentlyUpdatedWinsWithinKind() {
        let old = MockRule(name: "old", kind: .mock, match: match, updatedAt: Date(timeIntervalSince1970: 1))
        let new = MockRule(name: "new", kind: .mock, match: match, updatedAt: Date(timeIntervalSince1970: 2))

        #expect(MockRuleEngine.select(from: [new, old], url: url, method: .get)?.name == "new")
    }

    @Test func moreQueryItemsWinOverNewerRules() {
        let specific = URLMatch(kind: .contains, pattern: "/users", queryItems: [.init(name: "page", value: "2")])
        let filtered = MockRule(name: "page 2", kind: .mock, match: specific, updatedAt: Date(timeIntervalSince1970: 1))
        let general = MockRule(name: "any", kind: .mock, match: match, updatedAt: Date(timeIntervalSince1970: 2))
        let pageTwo = URL(string: "https://api.netlens.test/users?page=2")!

        #expect(MockRuleEngine.select(from: [general, filtered], url: pageTwo, method: .get)?.name == "page 2")
        #expect(MockRuleEngine.select(from: [general, filtered], url: url, method: .get)?.name == "any")
    }

    @Test func skipsDisabledRulesAndOtherMethods() {
        let disabled = MockRule(name: "disabled", kind: .mock, match: match, isEnabled: false)
        let post = MockRule(name: "post", kind: .mock, match: match, method: .post)

        #expect(MockRuleEngine.select(from: [disabled, post], url: url, method: .get) == nil)
        #expect(MockRuleEngine.select(from: [disabled, post], url: url, method: .post)?.name == "post")
    }
}

struct MockRuleRepositoryTests {
    private func temporaryRepository() -> MockRuleRepository {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        return MockRuleRepository(fileURL: directory.appending(path: "rules.json"))
    }

    @Test func roundTripsTextAndBinaryBodies() throws {
        let repository = temporaryRepository()
        let text = MockRule(
            name: "text",
            kind: .mock,
            match: URLMatch(kind: .exact, pattern: "api.netlens.test/users"),
            method: .get,
            response: MockResponse(statusCode: 201, body: Data(#"{"name":"Ana"}"#.utf8)),
            latency: 0.5
        )
        let binary = MockRule(
            name: "binary",
            kind: .breakpoint(phase: .request),
            match: URLMatch(kind: .wildcard, pattern: "*/avatar"),
            response: MockResponse(body: Data([0xFF, 0xD8, 0xFF]))
        )

        try repository.save([text, binary])
        let file = try String(contentsOf: repository.fileURL, encoding: .utf8)
        #expect(file.contains(#""schemaVersion" : 1"#))
        #expect(file.contains(#""body" : "{\"name\":\"Ana\"}""#))
        #expect(file.contains(#""bodyBase64" : "/9j/""#))

        let loaded = repository.load()
        #expect(loaded.map(\.id) == [text.id, binary.id])
        #expect(loaded[0].response == text.response)
        #expect(loaded[0].latency == 0.5)
        #expect(loaded[0].method == .get)
        #expect(loaded[1].kind == .breakpoint(phase: .request))
        #expect(loaded[1].response.body == Data([0xFF, 0xD8, 0xFF]))
        #expect(abs(loaded[0].updatedAt.timeIntervalSince(text.updatedAt)) < 0.001)
    }

    @Test func movesUnreadableFileAside() throws {
        let repository = temporaryRepository()
        try FileManager.default.createDirectory(at: repository.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":99,"rules":[]}"#.utf8).write(to: repository.fileURL)

        #expect(repository.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: repository.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: repository.backupURL.path))
    }

    @Test func engineSavesChangesForTheNextLaunch() async throws {
        let repository = temporaryRepository()
        let engine = MockRuleEngine(repository: repository)
        let rule = MockRule(name: "users", kind: .mock, match: URLMatch(kind: .contains, pattern: "/users"))

        await engine.upsert(rule)
        await engine.setEnabled(false, id: rule.id)
        await engine.flush()

        let relaunched = MockRuleEngine(repository: repository)
        let rules = await relaunched.allRules
        #expect(rules.map(\.id) == [rule.id])
        #expect(rules.first?.isEnabled == false)
    }

    @Test func saveNowSkipsTheDebounce() async throws {
        let repository = temporaryRepository()
        let engine = MockRuleEngine(repository: repository)
        let rule = MockRule(name: "users", kind: .mock, match: URLMatch(kind: .contains, pattern: "/users"))

        await engine.upsert(rule)
        await engine.saveNow()

        #expect(repository.load().map(\.id) == [rule.id])
    }
}

struct BreakpointQueueTests {
    private func breakpoint(timeout: TimeInterval = 60) -> PendingBreakpoint {
        PendingBreakpoint(
            id: UUID(),
            ruleName: "rule",
            method: .get,
            url: URL(string: "https://api.netlens.test"),
            payload: .response(EditableResponse(statusCode: 200, headers: [:], body: Data())),
            deadline: Date().addingTimeInterval(timeout)
        )
    }

    @Test(.timeLimit(.minutes(1)))
    func resumesOnceWithTheFirstResolution() async {
        let queue = BreakpointQueue(isPresented: true)
        let pending = breakpoint()
        let edited = PendingBreakpoint.Payload.response(EditableResponse(statusCode: 500, headers: [:], body: Data()))

        async let resolution = queue.suspend(pending)
        for await snapshot in await queue.updates() where snapshot.contains(where: { $0.id == pending.id }) {
            break
        }
        await queue.resolve(pending.id, with: .edited(edited))
        await queue.resolve(pending.id, with: .unchanged)

        #expect(await resolution == .edited(edited))
    }

    @Test(.timeLimit(.minutes(1)))
    func timesOutUnchanged() async {
        let queue = BreakpointQueue(isPresented: true)
        #expect(await queue.suspend(breakpoint(timeout: 0.05)) == .timedOut)
    }

    @Test func continuesUnchangedWithoutAnEditorOnScreen() async {
        let queue = BreakpointQueue()
        #expect(await queue.suspend(breakpoint()) == .unchanged)
    }

    @Test func editedRequestDropsRemovedHeaders() {
        var request = URLRequest(url: URL(string: "https://api.netlens.test/users")!)
        request.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var editable = EditableRequest(request, body: nil)
        editable.headers = ["X-Debug": "1"]
        let edited = editable.applied(to: request)

        #expect(edited.allHTTPHeaderFields == ["X-Debug": "1"])
    }

    @Test func cancellationBeforeRegistrationIsHonored() async {
        let queue = BreakpointQueue(isPresented: true)
        let pending = breakpoint()
        await queue.cancel(pending.id)
        #expect(await queue.suspend(pending) == .cancelled)
    }
}
