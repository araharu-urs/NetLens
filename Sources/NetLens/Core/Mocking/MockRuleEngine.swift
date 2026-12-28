//
//  MockRuleEngine.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Foundation
import os

actor MockRuleEngine {
    private var rules: [MockRule]
    private let repository: MockRuleRepository?
    private var saveTask: Task<Void, Never>?
    private var subscribers = Subscribers<[MockRule]>()

    /// Read synchronously by the interceptor so unmatched requests never wait on the actor.
    private nonisolated let snapshot: OSAllocatedUnfairLock<[MockRule]>

    private static let logger = Logger(subsystem: "NetLens", category: "MockRuleEngine")

    init(repository: MockRuleRepository?) {
        let rules = repository?.load() ?? []
        self.rules = rules
        self.repository = repository
        snapshot = OSAllocatedUnfairLock(initialState: rules)
    }

    deinit {
        subscribers.finishAll()
    }

    var allRules: [MockRule] {
        rules
    }

    nonisolated func rule(for request: HTTPTransaction.Request) -> MockRule? {
        Self.select(from: snapshot.withLock { $0 }, url: request.url, method: request.method)
    }

    /// Mocks win over breakpoints; within a kind the rule with more query items wins, then the most recently updated (ADR-004, ADR-028).
    static func select(from rules: [MockRule], url: URL?, method: HTTPMethodType) -> MockRule? {
        rules
            .filter { $0.isEnabled && $0.matches(url: url, method: method) }
            .max { lhs, rhs in
                let lhsIsMock = lhs.kind == .mock
                let rhsIsMock = rhs.kind == .mock
                if lhsIsMock != rhsIsMock {
                    return rhsIsMock
                }
                if lhs.match.queryItems.count != rhs.match.queryItems.count {
                    return lhs.match.queryItems.count < rhs.match.queryItems.count
                }
                return lhs.updatedAt < rhs.updatedAt
            }
    }

    func upsert(_ rule: MockRule) {
        var rule = rule
        rule.updatedAt = Date()
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        didChange()
    }

    func setEnabled(_ isEnabled: Bool, id: MockRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules[index].isEnabled != isEnabled else { return }
        rules[index].isEnabled = isEnabled
        rules[index].updatedAt = Date()
        didChange()
    }

    func delete(ids: Set<MockRule.ID>) {
        rules.removeAll { ids.contains($0.id) }
        didChange()
    }

    /// Imported rules are added; a rule with an existing ID replaces it (ADR-022). Imported dates are kept.
    func importRules(_ imported: [MockRule]) -> (added: Int, updated: Int) {
        var addedIDs: Set<MockRule.ID> = []
        var updatedIDs: Set<MockRule.ID> = []
        for rule in imported {
            if let index = rules.firstIndex(where: { $0.id == rule.id }) {
                rules[index] = rule
                if !addedIDs.contains(rule.id) {
                    updatedIDs.insert(rule.id)
                }
            } else {
                rules.append(rule)
                addedIDs.insert(rule.id)
            }
        }
        let added = addedIDs.count
        let updated = updatedIDs.count
        didChange()
        return (added, updated)
    }

    func updates() -> AsyncStream<[MockRule]> {
        subscribers.add(initial: rules) { [weak self] id in
            Task { await self?.removeSubscriber(id) }
        }
    }

    /// Waits for the pending debounced save.
    func flush() async {
        await saveTask?.value
    }

    /// Writes a pending change right away, for when the app may be suspended or NetLens stops.
    func saveNow() {
        guard let repository, let saveTask, !saveTask.isCancelled else { return }
        saveTask.cancel()
        self.saveTask = nil
        Self.persist(rules, to: repository)
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.remove(id)
    }

    private func didChange() {
        let rules = rules
        snapshot.withLock { $0 = rules }
        subscribers.yield(rules)
        scheduleSave()
    }

    private func scheduleSave() {
        guard let repository else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let rules = await self?.rules else { return }
            Self.persist(rules, to: repository)
        }
    }

    private static func persist(_ rules: [MockRule], to repository: MockRuleRepository) {
        do {
            try repository.save(rules)
        } catch {
            logger.error("Could not save rules: \(error)")
        }
    }
}
