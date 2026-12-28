//
//  URLSessionSwizzler.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import ObjectiveC
import os

/// Injects the interceptor into `.default` and `.ephemeral` configurations so custom sessions are captured.
enum URLSessionSwizzler {
    private static let isInstalled = OSAllocatedUnfairLock(initialState: false)

    static func install() {
        let shouldInstall = isInstalled.withLock { installed in
            defer { installed = true }
            return !installed
        }
        guard shouldInstall else { return }

        exchange(
            NSSelectorFromString("defaultSessionConfiguration"),
            with: #selector(URLSessionConfiguration.netlens_defaultSessionConfiguration)
        )
        exchange(
            NSSelectorFromString("ephemeralSessionConfiguration"),
            with: #selector(URLSessionConfiguration.netlens_ephemeralSessionConfiguration)
        )
    }

    private static func exchange(_ original: Selector, with replacement: Selector) {
        guard let originalMethod = class_getClassMethod(URLSessionConfiguration.self, original),
              let replacementMethod = class_getClassMethod(URLSessionConfiguration.self, replacement)
        else { return }
        method_exchangeImplementations(originalMethod, replacementMethod)
    }
}

extension URLSessionConfiguration {
    // After the exchange these calls reach the original implementations.
    @objc dynamic class func netlens_defaultSessionConfiguration() -> URLSessionConfiguration {
        netlens_defaultSessionConfiguration().injectingNetLens()
    }

    @objc dynamic class func netlens_ephemeralSessionConfiguration() -> URLSessionConfiguration {
        netlens_ephemeralSessionConfiguration().injectingNetLens()
    }

    private func injectingNetLens() -> URLSessionConfiguration {
        let interceptor = ObjectIdentifier(NetworkInterceptorProtocol.self)
        let others = (protocolClasses ?? []).filter { ObjectIdentifier($0) != interceptor }
        protocolClasses = [NetworkInterceptorProtocol.self] + others
        return self
    }
}
