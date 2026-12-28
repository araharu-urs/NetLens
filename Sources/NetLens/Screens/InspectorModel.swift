//
//  InspectorModel.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import Foundation
import Observation

enum TransactionFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case errors = "Errors"
    case mocked = "Mocked"

    var id: Self { self }

    func matches(_ transaction: HTTPTransaction) -> Bool {
        switch self {
        case .all: true
        case .errors: transaction.isFailure
        case .mocked: transaction.source == .mock
        }
    }
}

extension HTTPTransaction {
    var isFailure: Bool {
        (response?.statusCode ?? 0) >= 400 || errorDescription != nil
    }

    func matches(search text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return request.url?.absoluteString.localizedCaseInsensitiveContains(query) == true
            || graphQLOperation?.localizedCaseInsensitiveContains(query) == true
    }
}

@MainActor
@Observable
final class InspectorModel {
    var searchText = ""
    var filter = TransactionFilter.all
    private(set) var transactions: [HTTPTransaction] = []
    private(set) var rules: [MockRule] = []
    let sensitiveHeaders: Set<String>

    @ObservationIgnored private let store: NetworkStore
    @ObservationIgnored private let engine: MockRuleEngine
    @ObservationIgnored private var updatesTasks: [Task<Void, Never>] = []

    init(store: NetworkStore, engine: MockRuleEngine, sensitiveHeaders: Set<String>) {
        self.store = store
        self.engine = engine
        self.sensitiveHeaders = sensitiveHeaders
    }

    var visibleTransactions: [HTTPTransaction] {
        transactions.filter { filter.matches($0) && $0.matches(search: searchText) }
    }

    /// "42 requests · 2 mocked · 1 pending", leaving out the parts that are zero.
    var summary: String {
        guard !transactions.isEmpty else { return "No requests yet" }
        let mocked = transactions.count { $0.source == .mock }
        let pending = transactions.count { !$0.isCompleted }
        var parts = [transactions.count == 1 ? "1 request" : "\(transactions.count) requests"]
        if mocked > 0 {
            parts.append("\(mocked) mocked")
        }
        if pending > 0 {
            parts.append("\(pending) pending")
        }
        return parts.joined(separator: " · ")
    }

    func transaction(id: UUID) -> HTTPTransaction? {
        transactions.first { $0.id == id }
    }

    /// Transactions are throttled at 200 ms: the stream keeps only the newest snapshot while we sleep.
    func start() {
        guard updatesTasks.isEmpty else { return }
        updatesTasks = [
            Task { [weak self, store] in
                for await snapshot in await store.updates() {
                    self?.transactions = snapshot
                    try? await Task.sleep(for: .milliseconds(200))
                }
            },
            Task { [weak self, engine] in
                for await rules in await engine.updates() {
                    self?.rules = rules
                }
            },
        ]
    }

    func stop() {
        updatesTasks.forEach { $0.cancel() }
        updatesTasks = []
    }

    func clear() {
        transactions = []
        Task { [store] in await store.clear() }
    }

    func saveRule(_ rule: MockRule) {
        Task { [engine] in await engine.upsert(rule) }
    }

    func setRule(_ id: MockRule.ID, enabled: Bool) {
        if let index = rules.firstIndex(where: { $0.id == id }) {
            rules[index].isEnabled = enabled
        }
        Task { [engine] in await engine.setEnabled(enabled, id: id) }
    }

    func exportRules() throws -> ExportedFile {
        try ExportedFile.write(
            MockRuleRepository.encode(rules),
            named: ExportedFile.timestampedName("NetLens", extension: "netlens-mocks.json")
        )
    }

    func importRules(from url: URL) async throws -> (added: Int, updated: Int) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let imported = try MockRuleRepository.decode(Data(contentsOf: url))
        return await engine.importRules(imported)
    }

    func deleteRules(ids: Set<MockRule.ID>) {
        rules.removeAll { ids.contains($0.id) }
        Task { [engine] in await engine.delete(ids: ids) }
    }
}
