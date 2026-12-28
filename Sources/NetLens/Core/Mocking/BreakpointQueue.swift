//
//  BreakpointQueue.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation
import os

struct EditableRequest: Sendable, Hashable {
    var url: String
    var method: String
    var headers: [String: String]
    var body: Data

    init(url: String, method: String, headers: [String: String], body: Data) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }

    init(_ request: URLRequest, body: Data?) {
        self.init(
            url: request.url?.absoluteString ?? "",
            method: request.httpMethod ?? "GET",
            headers: request.allHTTPHeaderFields ?? [:],
            body: body ?? Data()
        )
    }

    /// Keeps the original request's properties (including the session's own) and replaces only what can be edited.
    func applied(to request: URLRequest) -> URLRequest {
        var edited = request
        // Assigning allHTTPHeaderFields merges, so removed headers must be cleared first.
        for name in (request.allHTTPHeaderFields ?? [:]).keys {
            edited.setValue(nil, forHTTPHeaderField: name)
        }
        edited.url = URL(string: url) ?? request.url
        edited.httpMethod = method
        edited.allHTTPHeaderFields = headers
        edited.httpBody = body.isEmpty ? nil : body
        return edited
    }
}

struct EditableResponse: Sendable, Hashable {
    var statusCode: Int
    var headers: [String: String]
    var body: Data

    init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    init(_ response: HTTPURLResponse, body: Data) {
        self.init(
            statusCode: response.statusCode,
            headers: HTTPTransaction.Response.headers(of: response),
            body: body
        )
    }
}

struct PendingBreakpoint: Identifiable, Sendable {
    enum Payload: Sendable, Hashable {
        case request(EditableRequest)
        case response(EditableResponse)
    }

    /// The transaction ID, so the editor and the list refer to the same request.
    let id: UUID
    let ruleName: String
    let method: HTTPMethodType
    let url: URL?
    let payload: Payload
    let deadline: Date
}

extension PendingBreakpoint {
    var isResponse: Bool {
        if case .response = payload { true } else { false }
    }
}

enum BreakpointResolution: Sendable, Equatable {
    case edited(PendingBreakpoint.Payload)
    case unchanged
    case timedOut
    case cancelled
}

/// Owns every paused request; each one is resumed exactly once (ADR-005).
actor BreakpointQueue {
    private var pending: [PendingBreakpoint] = []
    private var continuations: [UUID: CheckedContinuation<BreakpointResolution, Never>] = [:]
    private var cancelledIDs: Set<UUID> = []
    private var subscribers = Subscribers<[PendingBreakpoint]>()

    /// Without a visible editor, matching requests continue unchanged instead of waiting for the timeout.
    nonisolated let isPresented: OSAllocatedUnfairLock<Bool>

    init(isPresented: Bool = false) {
        self.isPresented = OSAllocatedUnfairLock(initialState: isPresented)
    }

    deinit {
        subscribers.finishAll()
    }

    func suspend(_ breakpoint: PendingBreakpoint) async -> BreakpointResolution {
        guard cancelledIDs.remove(breakpoint.id) == nil else { return .cancelled }
        guard isPresented.withLock({ $0 }) else { return .unchanged }

        let timeout = max(0, breakpoint.deadline.timeIntervalSinceNow)
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await self?.resolve(breakpoint.id, with: .timedOut)
        }
        defer { timer.cancel() }

        return await withCheckedContinuation { continuation in
            continuations[breakpoint.id] = continuation
            pending.append(breakpoint)
            publish()
        }
    }

    func resolve(_ id: UUID, with resolution: BreakpointResolution) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        pending.removeAll { $0.id == id }
        publish()
        continuation.resume(returning: resolution)
    }

    func resolveAll() {
        for id in continuations.keys {
            resolve(id, with: .unchanged)
        }
    }

    /// The client gave up on the request; it may arrive before the breakpoint is even registered.
    func cancel(_ id: UUID) {
        if continuations[id] == nil {
            cancelledIDs.insert(id)
        } else {
            resolve(id, with: .cancelled)
        }
    }

    func updates() -> AsyncStream<[PendingBreakpoint]> {
        subscribers.add(initial: pending) { [weak self] id in
            Task { await self?.removeSubscriber(id) }
        }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.remove(id)
    }

    private func publish() {
        subscribers.yield(pending)
    }
}
