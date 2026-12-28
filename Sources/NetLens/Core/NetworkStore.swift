//
//  NetworkStore.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation

actor NetworkStore {
    enum Event: Sendable {
        case started(HTTPTransaction)
        case finished(id: UUID, response: HTTPTransaction.Response?, errorDescription: String?, endDate: Date)
        /// `request` is the edited request, or `nil` when only the response changed.
        case breakpoint(id: UUID, request: HTTPTransaction.Request?, timedOut: Bool)
    }

    let capacity: Int
    let maxPayloadBytes: Int

    private var buffer: [HTTPTransaction?]
    private var head = 0
    private var count = 0
    private var indices: [UUID: Int] = [:]
    private var subscribers = Subscribers<[HTTPTransaction]>()
    private let events: AsyncStream<Event>.Continuation

    init(capacity: Int = 150, maxPayloadBytes: Int = 1_048_576) {
        let capacity = max(1, capacity)
        self.capacity = capacity
        self.maxPayloadBytes = maxPayloadBytes
        buffer = Array(repeating: nil, count: capacity)

        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        events = continuation
        Task { [weak self] in
            for await event in stream {
                await self?.apply(event)
            }
        }
    }

    deinit {
        events.finish()
        subscribers.finishAll()
    }

    /// Ordered entry point for the interceptor; events are applied in the order they are recorded.
    nonisolated func record(_ event: Event) {
        events.yield(event)
    }

    /// Newest first, without copying the whole buffer.
    private var recent: some Sequence<HTTPTransaction> {
        (0..<count).lazy.compactMap { [buffer, head, capacity] offset in
            buffer[(head - 1 - offset + capacity) % capacity]
        }
    }

    var transactions: [HTTPTransaction] {
        Array(recent)
    }

    func insert(_ transaction: HTTPTransaction) {
        if let evicted = buffer[head] {
            indices[evicted.id] = nil
        }
        var transaction = transaction
        transaction.duplicate = TrafficAnalysis.duplicate(of: transaction, in: recent)
        transaction.graphQLOperation = TrafficAnalysis.graphQLOperation(of: transaction.request)
        transaction.request.body = transaction.request.body.truncated(to: maxPayloadBytes)

        buffer[head] = transaction
        indices[transaction.id] = head
        head = (head + 1) % capacity
        count = min(count + 1, capacity)
        publish()
    }

    func finish(id: UUID, response: HTTPTransaction.Response?, errorDescription: String?, endDate: Date) {
        guard let index = indices[id], var transaction = buffer[index] else { return }
        if var response {
            response.body = response.body.truncated(to: maxPayloadBytes)
            transaction.response = response
        }
        transaction.errorDescription = errorDescription
        transaction.endDate = endDate
        buffer[index] = transaction
        publish()
    }

    func markBreakpoint(id: UUID, request: HTTPTransaction.Request?, timedOut: Bool) {
        guard let index = indices[id], var transaction = buffer[index] else { return }
        if timedOut {
            transaction.breakpointTimedOut = true
        } else {
            transaction.source = .breakpoint
        }
        if var request {
            request.body = request.body.truncated(to: maxPayloadBytes)
            transaction.request = request
        }
        buffer[index] = transaction
        publish()
    }

    func clear() {
        buffer = Array(repeating: nil, count: capacity)
        head = 0
        count = 0
        indices.removeAll()
        publish()
    }

    func updates() -> AsyncStream<[HTTPTransaction]> {
        subscribers.add(initial: transactions) { [weak self] id in
            Task { await self?.removeSubscriber(id) }
        }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.remove(id)
    }

    private func publish() {
        guard !subscribers.isEmpty else { return }
        subscribers.yield(transactions)
    }

    private func apply(_ event: Event) {
        switch event {
        case .started(let transaction):
            insert(transaction)
        case .finished(let id, let response, let errorDescription, let endDate):
            finish(id: id, response: response, errorDescription: errorDescription, endDate: endDate)
        case .breakpoint(let id, let request, let timedOut):
            markBreakpoint(id: id, request: request, timedOut: timedOut)
        }
    }
}
