//
//  NetworkInterceptorProtocol.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import os

final class NetworkInterceptorProtocol: URLProtocol, @unchecked Sendable {
    typealias ChallengeHandler = @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void

    static let handledKey = "NetLensHandled"

    private struct LoadingState: Sendable {
        var task: URLSessionDataTask?
        var transactionID: UUID?
        var runtime: NetLensRuntime?
        var rule: MockRule?
        var response: HTTPURLResponse?
        var body = BodyAccumulator(limit: .max)
        var heldBody = Data()
        var challengeHandler: ChallengeHandler?
        var work: Task<Void, Never>?
        var holdsResponse = false
        var isPausedAtBreakpoint = false
        var isStopped = false
        var isRedirected = false
        var isRecorded = false
    }

    private let state = OSAllocatedUnfairLock(initialState: LoadingState())

    private var isStopped: Bool {
        state.withLock { $0.isStopped }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard NetLensRuntime.active != nil,
              let scheme = request.url?.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              property(forKey: handledKey, in: request) == nil
        else { return false }
        return true
    }

    override class func canInit(with task: URLSessionTask) -> Bool {
        guard let request = task.currentRequest else { return false }
        switch task {
        case is URLSessionUploadTask:
            // Checked first because upload tasks subclass URLSessionDataTask (ADR-027).
            guard NetLensRuntime.active?.configuration.capturesUploadTasks == true else { return false }
        case is URLSessionDataTask, is URLSessionDownloadTask:
            break
        default:
            return false
        }
        return canInit(with: request)
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let runtime = NetLensRuntime.active
        let bodyData = Self.bodyData(of: request)
        let captured = HTTPTransaction.Request(request, body: bodyData)
        let rule = runtime?.rules.rule(for: captured)

        let transaction = HTTPTransaction(request: captured, source: rule?.kind == .mock ? .mock : .network)
        state.withLock {
            $0.transactionID = transaction.id
            $0.runtime = runtime
            $0.rule = rule
            $0.body = BodyAccumulator(limit: runtime?.configuration.maxPayloadBytes ?? .max)
            $0.holdsResponse = rule?.breakpointPhase?.pausesResponse ?? false
        }
        runtime?.store.record(.started(transaction))

        guard let rule, let runtime else {
            forward(request, body: bodyData)
            return
        }
        switch rule.kind {
        case .mock:
            serve(rule.response, after: rule.latency ?? runtime.configuration.mockLatency)
        case .breakpoint(let phase) where phase.pausesRequest:
            let request = request
            startWork {
                await self.pauseRequest(request, body: bodyData, rule: rule, runtime: runtime)
            }
        case .breakpoint:
            forward(request, body: bodyData)
        }
    }

    override func stopLoading() {
        let (task, work, pausedID, breakpoints) = state.withLock { state in
            state.isStopped = true
            return (state.task, state.work, state.isPausedAtBreakpoint ? state.transactionID : nil, state.runtime?.breakpoints)
        }
        task?.cancel()
        work?.cancel()
        if let pausedID, let breakpoints {
            Task { await breakpoints.cancel(pausedID) }
        }
        recordFinish(error: URLError(.cancelled))
        resolveChallenge(.cancelAuthenticationChallenge, nil)
    }
}

extension NetworkInterceptorProtocol {
    func didReceive(_ response: URLResponse) {
        let isHeld = state.withLock {
            $0.response = response as? HTTPURLResponse
            return $0.holdsResponse || $0.isStopped
        }
        guard !isHeld else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    func didLoad(_ data: Data) {
        let isHeld = state.withLock {
            $0.body.append(data)
            if $0.holdsResponse {
                $0.heldBody.append(data)
            }
            return $0.holdsResponse || $0.isStopped
        }
        guard !isHeld else { return }
        client?.urlProtocol(self, didLoad: data)
    }

    /// Each hop is recorded on its own; the client re-issues the new request, which is intercepted again.
    func didRedirect(_ response: HTTPURLResponse, to newRequest: URLRequest) {
        let redirect = (newRequest as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.removeProperty(forKey: Self.handledKey, in: redirect)

        let task = state.withLock {
            $0.response = response
            $0.isRedirected = true
            return $0.task
        }
        recordFinish(error: nil)

        client?.urlProtocol(self, wasRedirectedTo: redirect as URLRequest, redirectResponse: response)
        task?.cancel()
        client?.urlProtocol(self, didFailWithError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    func didReceive(_ challenge: URLAuthenticationChallenge, completionHandler: @escaping ChallengeHandler) {
        let isStopped = state.withLock {
            $0.challengeHandler = completionHandler
            return $0.isStopped
        }
        guard !isStopped, let client else {
            resolveChallenge(.performDefaultHandling, nil)
            return
        }
        client.urlProtocol(self, didReceive: URLAuthenticationChallenge(authenticationChallenge: challenge, sender: self))
    }

    func didComplete(with error: (any Error)?) {
        let (isStopped, isRedirected, pausesResponse, rule, runtime) = state.withLock {
            ($0.isStopped, $0.isRedirected, $0.holdsResponse && $0.response != nil, $0.rule, $0.runtime)
        }
        guard !isStopped, !isRedirected else {
            recordFinish(error: error)
            return
        }
        if error == nil, pausesResponse, let rule, let runtime {
            startWork {
                await self.pauseResponse(rule: rule, runtime: runtime)
            }
            return
        }

        recordFinish(error: error)
        if let error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

private extension NetworkInterceptorProtocol {
    func forward(_ request: URLRequest, body: Data?) {
        let forwarded = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        forwarded.httpBody = body
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: forwarded)

        let transport = state.withLock { $0.runtime?.transport } ?? .shared
        let task = transport.start(forwarded as URLRequest, for: self, from: self.task)
        let isStopped = state.withLock {
            $0.task = task
            return $0.isStopped
        }
        if isStopped {
            task.cancel()
        }
    }

    func startWork(_ operation: @escaping @Sendable () async -> Void) {
        let work = Task { await operation() }
        state.withLock { $0.work = work }
    }

    func serve(_ mock: MockResponse, after latency: TimeInterval) {
        guard let url = request.url else { return }
        startWork {
            try? await Task.sleep(for: .seconds(latency))
            guard !Task.isCancelled, !self.isStopped else { return }
            self.deliver(mock.httpResponse(for: url), data: mock.body)
        }
    }

    func pauseRequest(_ request: URLRequest, body: Data?, rule: MockRule, runtime: NetLensRuntime) async {
        let original = EditableRequest(request, body: body)
        let resolution = await pause(.request(original), url: request.url, rule: rule, runtime: runtime)
        guard let id = state.withLock({ $0.transactionID }), !isStopped else { return }

        switch resolution {
        case .edited(.request(let edited)) where edited != original:
            let editedRequest = edited.applied(to: request)
            let editedBody = edited.body.isEmpty ? nil : edited.body
            runtime.store.record(.breakpoint(id: id, request: .init(editedRequest, body: editedBody), timedOut: false))
            forward(editedRequest, body: editedBody)
        case .timedOut:
            runtime.store.record(.breakpoint(id: id, request: nil, timedOut: true))
            forward(request, body: body)
        default:
            forward(request, body: body)
        }
    }

    func pauseResponse(rule: MockRule, runtime: NetLensRuntime) async {
        guard let (response, data) = state.withLock({ state in state.response.map { ($0, state.heldBody) } }) else { return }
        let original = EditableResponse(response, body: data)
        let resolution = await pause(.response(original), url: response.url, rule: rule, runtime: runtime)
        guard let id = state.withLock({ $0.transactionID }), !isStopped else { return }

        switch resolution {
        case .edited(.response(let edited)) where edited != original:
            runtime.store.record(.breakpoint(id: id, request: nil, timedOut: false))
            let url = response.url ?? request.url ?? URL(filePath: "/")
            deliver(.synthesized(url: url, statusCode: edited.statusCode, headers: edited.headers), data: edited.body)
        case .timedOut:
            runtime.store.record(.breakpoint(id: id, request: nil, timedOut: true))
            deliver(response, data: data)
        default:
            deliver(response, data: data)
        }
    }

    func pause(
        _ payload: PendingBreakpoint.Payload,
        url: URL?,
        rule: MockRule,
        runtime: NetLensRuntime
    ) async -> BreakpointResolution {
        // Checked under the same lock stopLoading uses, so a stop either sees the pause or prevents it.
        let id = state.withLock { state -> UUID? in
            guard !state.isStopped else { return nil }
            state.isPausedAtBreakpoint = true
            return state.transactionID
        }
        guard let id else { return .cancelled }

        let resolution = await runtime.breakpoints.suspend(PendingBreakpoint(
            id: id,
            ruleName: rule.name,
            method: HTTPMethodType(rawValue: request.httpMethod ?? "GET"),
            url: url,
            payload: payload,
            deadline: Date().addingTimeInterval(runtime.configuration.breakpointTimeout)
        ))
        state.withLock { $0.isPausedAtBreakpoint = false }
        return resolution
    }

    /// Hands a complete response to the client, used by mocks and by responses held at a breakpoint.
    func deliver(_ response: HTTPURLResponse, data: Data) {
        let isStopped = state.withLock {
            guard !$0.isStopped else { return true }
            $0.response = response
            $0.body = BodyAccumulator(limit: $0.body.limit)
            $0.body.append(data)
            return false
        }
        guard !isStopped else { return }
        recordFinish(error: nil)

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    func recordFinish(error: (any Error)?) {
        let finished = state.withLock { state -> LoadingState? in
            guard !state.isRecorded else { return nil }
            state.isRecorded = true
            return state
        }
        guard let finished, let id = finished.transactionID, let store = finished.runtime?.store else { return }

        store.record(.finished(
            id: id,
            response: finished.response.map { HTTPTransaction.Response($0, body: finished.body.body) },
            errorDescription: error?.localizedDescription,
            endDate: Date()
        ))
    }

    func resolveChallenge(_ disposition: URLSession.AuthChallengeDisposition, _ credential: URLCredential?) {
        let handler = state.withLock { state -> ChallengeHandler? in
            defer { state.challengeHandler = nil }
            return state.challengeHandler
        }
        handler?(disposition, credential)
    }

    /// URLSession hands bodies to protocols as streams, so they are read once and re-attached as data.
    static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }

        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

extension NetworkInterceptorProtocol: URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {
        resolveChallenge(.useCredential, credential)
    }

    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {
        resolveChallenge(.useCredential, nil)
    }

    func cancel(_ challenge: URLAuthenticationChallenge) {
        resolveChallenge(.cancelAuthenticationChallenge, nil)
    }

    func performDefaultHandling(for challenge: URLAuthenticationChallenge) {
        resolveChallenge(.performDefaultHandling, nil)
    }

    func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) {
        resolveChallenge(.rejectProtectionSpace, nil)
    }
}

private struct BodyAccumulator: Sendable {
    let limit: Int
    private var data = Data()
    private var byteCount = 0

    init(limit: Int) {
        self.limit = limit
    }

    mutating func append(_ chunk: Data) {
        byteCount += chunk.count
        if byteCount <= limit {
            data.append(chunk)
        } else if !data.isEmpty {
            data = Data()
        }
    }

    var body: HTTPTransaction.Body {
        byteCount > limit
            ? HTTPTransaction.Body(data: nil, byteCount: byteCount, isTruncated: true)
            : HTTPTransaction.Body(data: data)
    }
}
