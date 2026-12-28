//
//  NetLens.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import UIKit

@MainActor
public enum NetLens {
    private static var backgroundObserver: (any NSObjectProtocol)?

    public static var isRunning: Bool {
        NetLensRuntime.active != nil
    }

    public static func start(configuration: NetLensConfiguration = .init()) {
        guard configuration.isEnabled, NetLensRuntime.active == nil else { return }
        NetLensRuntime.activate(NetLensRuntime(configuration: configuration))
        URLProtocol.registerClass(NetworkInterceptorProtocol.self)
        URLSessionSwizzler.install()
        observeBackground()

        if configuration.showsFloatingButton {
            show()
        }
    }

    public static func stop() {
        hide()
        URLProtocol.unregisterClass(NetworkInterceptorProtocol.self)
        if let rules = NetLensRuntime.active?.rules {
            Task { await rules.saveNow() }
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        backgroundObserver = nil
        NetLensRuntime.deactivate()
    }

    public static func show() {
        guard let runtime = NetLensRuntime.active else { return }
        FloatingWindowCoordinator.shared.show(runtime: runtime)
    }

    public static func hide() {
        FloatingWindowCoordinator.shared.hide()
    }

    /// Rule saves are debounced; write any pending change before the app can be suspended.
    private static func observeBackground() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                guard let rules = NetLensRuntime.active?.rules else { return }
                let task = UIApplication.shared.beginBackgroundTask()
                Task {
                    await rules.saveNow()
                    UIApplication.shared.endBackgroundTask(task)
                }
            }
        }
    }
}
