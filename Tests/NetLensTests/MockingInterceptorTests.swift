//
//  MockingInterceptorTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation
import Testing
@testable import NetLens

/// Lives in the serialized interceptor suite because it activates the process-wide runtime.
extension NetworkInterceptorTests {
    private func activate(_ rule: MockRule, timeout: TimeInterval = 60) async -> NetLensRuntime {
        let rules = MockRuleEngine(repository: nil)
        await rules.upsert(rule)
        let runtime = NetLensRuntime(
            configuration: .init(breakpointTimeout: timeout, mockLatency: 0),
            store: NetworkStore(),
            transport: .stubbed(),
            rules: rules,
            breakpoints: BreakpointQueue(isPresented: true)
        )
        NetLensRuntime.activate(runtime)
        return runtime
    }

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func firstCompleted(in store: NetworkStore) async -> HTTPTransaction? {
        for await snapshot in await store.updates() where snapshot.first?.isCompleted == true {
            return snapshot.first
        }
        return nil
    }

    private func firstPending(in queue: BreakpointQueue) async -> PendingBreakpoint? {
        for await pending in await queue.updates() where !pending.isEmpty {
            return pending.first
        }
        return nil
    }

    @Test(.timeLimit(.minutes(1)))
    func servesMocksWithoutTouchingTheNetwork() async throws {
        let rule = MockRule(
            name: "users",
            kind: .mock,
            match: URLMatch(kind: .wildcard, pattern: "api.netlens.test/users/*"),
            response: MockResponse(statusCode: 418, headers: ["Content-Type": "application/json", "Content-Length": "999"], body: Data(#"{"mocked":true}"#.utf8))
        )
        let runtime = await activate(rule)
        defer { NetLensRuntime.deactivate() }
        let requestsBefore = StubURLProtocol.requestCount

        let (data, response) = try await session().data(from: URL(string: "https://api.netlens.test/users/7?fields=all")!)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 418)
        #expect(http.value(forHTTPHeaderField: "Content-Length") == nil)
        #expect(data == Data(#"{"mocked":true}"#.utf8))
        #expect(StubURLProtocol.requestCount == requestsBefore)

        let transaction = try #require(await firstCompleted(in: runtime.store))
        #expect(transaction.source == .mock)
        #expect(transaction.response?.statusCode == 418)
    }

    @Test(.timeLimit(.minutes(1)))
    func sendsTheRequestEditedAtABreakpoint() async throws {
        let rule = MockRule(name: "bp", kind: .breakpoint(phase: .request), match: URLMatch(kind: .contains, pattern: "/orders"))
        let runtime = await activate(rule)
        defer { NetLensRuntime.deactivate() }

        async let result = session().data(from: URL(string: "https://api.netlens.test/orders")!)

        let pending = try #require(await firstPending(in: runtime.breakpoints))
        guard case .request(var request) = pending.payload else {
            Issue.record("Expected a request breakpoint")
            return
        }
        request.url = "https://api.netlens.test/orders?edited=1"
        request.headers["X-Edited"] = "yes"
        await runtime.breakpoints.resolve(pending.id, with: .edited(.request(request)))

        let (_, response) = try await result
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(StubURLProtocol.lastRequest?.url?.query == "edited=1")
        #expect(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "X-Edited") == "yes")

        let transaction = try #require(await firstCompleted(in: runtime.store))
        #expect(transaction.source == .breakpoint)
        #expect(transaction.request.headers["X-Edited"] == "yes")
    }

    @Test(.timeLimit(.minutes(1)))
    func deliversTheResponseEditedAtABreakpoint() async throws {
        let rule = MockRule(name: "bp", kind: .breakpoint(phase: .response), match: URLMatch(kind: .contains, pattern: "/profile"))
        let runtime = await activate(rule)
        defer { NetLensRuntime.deactivate() }

        async let result = session().data(from: URL(string: "https://api.netlens.test/profile")!)

        let pending = try #require(await firstPending(in: runtime.breakpoints))
        guard case .response(var response) = pending.payload else {
            Issue.record("Expected a response breakpoint")
            return
        }
        #expect(response.statusCode == 201)
        #expect(response.body == StubURLProtocol.responseBody)
        response.statusCode = 503
        response.body = Data(#"{"ok":false}"#.utf8)
        await runtime.breakpoints.resolve(pending.id, with: .edited(.response(response)))

        let (data, urlResponse) = try await result
        #expect((urlResponse as? HTTPURLResponse)?.statusCode == 503)
        #expect(data == Data(#"{"ok":false}"#.utf8))

        let transaction = try #require(await firstCompleted(in: runtime.store))
        #expect(transaction.source == .breakpoint)
        #expect(transaction.response?.statusCode == 503)
    }

    @Test(.timeLimit(.minutes(1)))
    func continuesUnchangedWhenTheBreakpointTimesOut() async throws {
        let rule = MockRule(name: "bp", kind: .breakpoint(phase: .both), match: URLMatch(kind: .contains, pattern: "/slow"))
        let runtime = await activate(rule, timeout: 0.1)
        defer { NetLensRuntime.deactivate() }

        let (data, response) = try await session().data(from: URL(string: "https://api.netlens.test/slow")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(data == StubURLProtocol.responseBody)

        let transaction = try #require(await firstCompleted(in: runtime.store))
        #expect(transaction.breakpointTimedOut)
        #expect(transaction.source == .network)
    }
}
