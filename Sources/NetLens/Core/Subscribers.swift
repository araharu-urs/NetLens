//
//  Subscribers.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import Foundation

/// Fans a value out to every listener; each stream keeps only the newest value.
struct Subscribers<Value: Sendable> {
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]

    var isEmpty: Bool {
        continuations.isEmpty
    }

    mutating func add(initial: Value, onTermination: @escaping @Sendable (UUID) -> Void) -> AsyncStream<Value> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { _ in onTermination(id) }
        continuations[id] = continuation
        continuation.yield(initial)
        return stream
    }

    mutating func remove(_ id: UUID) {
        continuations[id] = nil
    }

    func yield(_ value: Value) {
        continuations.values.forEach { $0.yield(value) }
    }

    func finishAll() {
        continuations.values.forEach { $0.finish() }
    }
}
