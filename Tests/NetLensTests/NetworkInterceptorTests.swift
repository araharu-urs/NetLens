//
//  NetworkInterceptorTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import os
import Testing
@testable import NetLens

/// Touches the process-wide runtime, so tests run one at a time.
@Suite(.serialized)
struct NetworkInterceptorTests {
    @Test func doesNotInterceptWhenInactive() {
        NetLensRuntime.deactivate()
        let request = URLRequest(url: URL(string: "https://api.netlens.test")!)
        #expect(!NetworkInterceptorProtocol.canInit(with: request))
    }

    @Test func skipsHandledAndNonHTTPRequests() throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let http = URLRequest(url: URL(string: "https://api.netlens.test")!)
        #expect(NetworkInterceptorProtocol.canInit(with: http))

        let file = URLRequest(url: URL(string: "file:///tmp/data.json")!)
        #expect(!NetworkInterceptorProtocol.canInit(with: file))

        let handled = try #require((http as NSURLRequest).mutableCopy() as? NSMutableURLRequest)
        URLProtocol.setProperty(true, forKey: NetworkInterceptorProtocol.handledKey, in: handled)
        #expect(!NetworkInterceptorProtocol.canInit(with: handled as URLRequest))
    }

    @Test(.timeLimit(.minutes(1)))
    func capturesRequestFromCustomSession() async throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self]
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: URL(string: "https://api.netlens.test/users?page=1")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"name":"Ana"}"#.utf8)

        let (data, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(data == StubURLProtocol.responseBody)

        var captured: HTTPTransaction?
        for await snapshot in await store.updates() where snapshot.first?.isCompleted == true {
            captured = snapshot.first
            break
        }

        let transaction = try #require(captured)
        #expect(transaction.request.url?.absoluteString == "https://api.netlens.test/users?page=1")
        #expect(transaction.request.method == .post)
        #expect(transaction.request.headers["Content-Type"] == "application/json")
        #expect(transaction.request.body.data == Data(#"{"name":"Ana"}"#.utf8))
        #expect(transaction.response?.statusCode == 201)
        #expect(transaction.response?.headers["Content-Type"] == "application/json")
        #expect(transaction.response?.body.data == StubURLProtocol.responseBody)
        #expect(transaction.duration != nil)
        #expect(StubURLProtocol.receivedHandledRequest)
    }

    @Test(.timeLimit(.minutes(1)))
    func capturesRequestFromSharedSession() async throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        URLProtocol.registerClass(NetworkInterceptorProtocol.self)
        defer {
            URLProtocol.unregisterClass(NetworkInterceptorProtocol.self)
            NetLensRuntime.deactivate()
        }

        let (_, response) = try await URLSession.shared.data(from: URL(string: "https://api.netlens.test/shared")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)

        for await snapshot in await store.updates() where snapshot.first?.isCompleted == true {
            #expect(snapshot.first?.request.url?.path == "/shared")
            #expect(snapshot.first?.request.method == .get)
            break
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func capturesDownloadTask() async throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self]
        let session = URLSession(configuration: configuration)

        let (fileURL, response) = try await session.download(from: URL(string: "https://api.netlens.test/avatar.jpeg")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(try Data(contentsOf: fileURL) == StubURLProtocol.responseBody)

        for await snapshot in await store.updates() where snapshot.first?.isCompleted == true {
            #expect(snapshot.first?.request.url?.path == "/avatar.jpeg")
            #expect(snapshot.first?.response?.body.data == StubURLProtocol.responseBody)
            break
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func capturesUploadTaskBodies() async throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self]
        let session = URLSession(configuration: configuration)

        var request = URLRequest(url: URL(string: "https://api.netlens.test/upload")!)
        request.httpMethod = "POST"
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try Data(#"{"file":true}"#.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let (_, response) = try await session.upload(for: request, fromFile: file)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)

        for await snapshot in await store.updates() where snapshot.first?.isCompleted == true {
            #expect(snapshot.first?.request.body.data == Data(#"{"file":true}"#.utf8))
            break
        }
    }

    @Test func skipsUploadTasksWhenDisabled() {
        NetLensRuntime.activate(.init(configuration: .init(capturesUploadTasks: false), store: NetworkStore(), transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let session = URLSession(configuration: .ephemeral)
        let request = URLRequest(url: URL(string: "https://api.netlens.test/upload")!)
        #expect(!NetworkInterceptorProtocol.canInit(with: session.uploadTask(with: request, from: Data("x".utf8))))
        #expect(NetworkInterceptorProtocol.canInit(with: session.dataTask(with: request)))
    }

    @Test(.timeLimit(.minutes(1)))
    func recordsEachRedirectHop() async throws {
        let store = NetworkStore()
        NetLensRuntime.activate(.init(configuration: .init(), store: store, transport: .stubbed()))
        defer { NetLensRuntime.deactivate() }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self]
        let session = URLSession(configuration: configuration)

        let (data, response) = try await session.data(from: URL(string: "https://api.netlens.test/redirect")!)
        #expect(response.url?.path == "/final")
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(data == StubURLProtocol.responseBody)

        for await snapshot in await store.updates() where snapshot.count == 2 && snapshot.allSatisfy(\.isCompleted) {
            #expect(snapshot.map { $0.request.url?.path } == ["/final", "/redirect"])
            #expect(snapshot.map { $0.response?.statusCode } == [201, 302])
            break
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func forwardsThroughAMirrorOfTheAppSession() async throws {
        let mirroring = InterceptorSession(configuration: .ephemeral, mirrorsAppSessions: true)
        NetLensRuntime.activate(.init(configuration: .init(), store: NetworkStore(), transport: mirroring))
        defer { NetLensRuntime.deactivate() }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkInterceptorProtocol.self, StubURLProtocol.self]
        configuration.timeoutIntervalForRequest = 7
        let session = URLSession(configuration: configuration)

        let (_, response) = try await session.data(from: URL(string: "https://api.netlens.test/mirrored")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 201)
        #expect(StubURLProtocol.receivedHandledRequest)
        #expect(StubURLProtocol.lastSessionTimeout == 7)
    }

    @Test func forwardsAuthenticationChallengesToTheClient() throws {
        let client = ChallengeCapturingClient()
        let loader = NetworkInterceptorProtocol(
            request: URLRequest(url: URL(string: "https://api.netlens.test")!),
            cachedResponse: nil,
            client: client
        )
        let challenge = URLAuthenticationChallenge(
            protectionSpace: URLProtectionSpace(
                host: "api.netlens.test",
                port: 443,
                protocol: NSURLProtectionSpaceHTTPS,
                realm: nil,
                authenticationMethod: NSURLAuthenticationMethodHTTPBasic
            ),
            proposedCredential: nil,
            previousFailureCount: 0,
            failureResponse: nil,
            error: nil,
            sender: loader
        )

        let resolution = OSAllocatedUnfairLock<(URLSession.AuthChallengeDisposition, URLCredential?)?>(initialState: nil)
        loader.didReceive(challenge) { disposition, credential in
            resolution.withLock { $0 = (disposition, credential) }
        }

        let forwarded = try #require(client.challenge)
        let credential = URLCredential(user: "qa", password: "secret", persistence: .none)
        forwarded.sender?.use(credential, for: forwarded)

        let result = try #require(resolution.withLock { $0 })
        #expect(result.0 == .useCredential)
        #expect(result.1?.user == "qa")
    }
}

final class ChallengeCapturingClient: NSObject, URLProtocolClient, @unchecked Sendable {
    private(set) var challenge: URLAuthenticationChallenge?

    func urlProtocol(_ protocol: URLProtocol, didReceive challenge: URLAuthenticationChallenge) {
        self.challenge = challenge
    }

    func urlProtocol(_ protocol: URLProtocol, wasRedirectedTo request: URLRequest, redirectResponse: URLResponse) {}
    func urlProtocol(_ protocol: URLProtocol, cachedResponseIsValid cachedResponse: CachedURLResponse) {}
    func urlProtocol(_ protocol: URLProtocol, didReceive response: URLResponse, cacheStoragePolicy policy: URLCache.StoragePolicy) {}
    func urlProtocol(_ protocol: URLProtocol, didLoad data: Data) {}
    func urlProtocolDidFinishLoading(_ protocol: URLProtocol) {}
    func urlProtocol(_ protocol: URLProtocol, didFailWithError error: any Error) {}
    func urlProtocol(_ protocol: URLProtocol, didCancel challenge: URLAuthenticationChallenge) {}
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    static let responseBody = Data(#"{"ok":true}"#.utf8)
    nonisolated(unsafe) static var receivedHandledRequest = false
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var requestCount = 0
    nonisolated(unsafe) static var lastSessionTimeout: TimeInterval?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.receivedHandledRequest = URLProtocol.property(forKey: NetworkInterceptorProtocol.handledKey, in: request) != nil
        Self.lastRequest = request
        Self.requestCount += 1
        Self.lastSessionTimeout = (task?.value(forKey: "session") as? URLSession)?.configuration.timeoutIntervalForRequest

        if request.url?.path == "/redirect" {
            let destination = URL(string: "https://api.netlens.test/final")!
            let redirect = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": destination.absoluteString]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: destination), redirectResponse: redirect)
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }

        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 201,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension InterceptorSession {
    static func stubbed() -> InterceptorSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return InterceptorSession(configuration: configuration)
    }
}

struct SessionMirrorsTests {
    @Test func reusesTheMirrorAndEvictsTheOldest() {
        var mirrors = SessionMirrors()
        let sessions = (0...SessionMirrors.capacity).map { _ in URLSession(configuration: .ephemeral) }

        let (first, _) = mirrors.upstream(for: sessions[0])
        #expect(mirrors.upstream(for: sessions[0]).0 === first)

        var evicted: [InterceptorSession] = []
        for session in sessions.dropFirst() {
            if let old = mirrors.upstream(for: session).evicted {
                evicted.append(old)
            }
        }
        #expect(evicted.count == 1)
        #expect(evicted.first === first)
    }
}
