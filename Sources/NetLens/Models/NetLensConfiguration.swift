//
//  NetLensConfiguration.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation

public struct NetLensConfiguration: Sendable {
    public static let defaultSensitiveHeaders: Set<String> = [
        "Authorization",
        "Cookie",
        "Set-Cookie",
        "Proxy-Authorization",
        "X-API-Key",
    ]

    public var isEnabled: Bool
    public var showsFloatingButton: Bool
    public var maxRecords: Int
    public var maxPayloadBytes: Int
    public var sensitiveHeaders: Set<String>
    public var breakpointTimeout: TimeInterval
    public var mockLatency: TimeInterval
    public var capturesUploadTasks: Bool

    public init(
        isEnabled: Bool = true,
        showsFloatingButton: Bool = true,
        maxRecords: Int = 150,
        maxPayloadBytes: Int = 1_048_576,
        sensitiveHeaders: Set<String> = NetLensConfiguration.defaultSensitiveHeaders,
        breakpointTimeout: TimeInterval = 60,
        mockLatency: TimeInterval = 0.15,
        capturesUploadTasks: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.showsFloatingButton = showsFloatingButton
        self.maxRecords = maxRecords
        self.maxPayloadBytes = maxPayloadBytes
        self.sensitiveHeaders = sensitiveHeaders
        self.breakpointTimeout = breakpointTimeout
        self.mockLatency = mockLatency
        self.capturesUploadTasks = capturesUploadTasks
    }
}
