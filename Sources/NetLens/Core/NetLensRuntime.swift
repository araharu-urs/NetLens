//
//  NetLensRuntime.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import os

struct NetLensRuntime: Sendable {
    let configuration: NetLensConfiguration
    let store: NetworkStore
    let transport: InterceptorSession
    let rules: MockRuleEngine
    let breakpoints: BreakpointQueue

    init(
        configuration: NetLensConfiguration,
        store: NetworkStore,
        transport: InterceptorSession,
        rules: MockRuleEngine = MockRuleEngine(repository: nil),
        breakpoints: BreakpointQueue = BreakpointQueue()
    ) {
        self.configuration = configuration
        self.store = store
        self.transport = transport
        self.rules = rules
        self.breakpoints = breakpoints
    }

    private static let current = OSAllocatedUnfairLock<NetLensRuntime?>(initialState: nil)

    static var active: NetLensRuntime? {
        current.withLock { $0 }
    }

    static func activate(_ runtime: NetLensRuntime) {
        current.withLock { $0 = runtime }
    }

    static func deactivate() {
        current.withLock { $0 = nil }
    }
}

extension NetLensRuntime {
    init(configuration: NetLensConfiguration) {
        self.init(
            configuration: configuration,
            store: NetworkStore(capacity: configuration.maxRecords, maxPayloadBytes: configuration.maxPayloadBytes),
            transport: .shared,
            rules: MockRuleEngine(repository: .default)
        )
    }
}
