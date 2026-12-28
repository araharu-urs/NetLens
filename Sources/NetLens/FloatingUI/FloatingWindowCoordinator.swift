//
//  FloatingWindowCoordinator.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import UIKit

@MainActor
final class FloatingWindowCoordinator {
    static let shared = FloatingWindowCoordinator()

    private(set) var window: PassthroughWindow?
    private var controller: FloatingBubbleController?
    private var runtime: NetLensRuntime?
    private var updatesTasks: [Task<Void, Never>] = []
    private var sceneObserver: (any NSObjectProtocol)?
    private var requestCount = 0
    private var hasPendingRequests = false
    private var hasActiveRules = false
    private var pendingBreakpoints: [PendingBreakpoint] = []

    func show(runtime: NetLensRuntime) {
        guard self.runtime == nil else { return }
        self.runtime = runtime
        runtime.breakpoints.isPresented.withLock { $0 = true }

        // start() may run before any scene connects; attach once one becomes active.
        sceneObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                self?.attach(to: scene)
            }
        }
        attach(to: Self.activeScene())
        observe(runtime)
    }

    func hide() {
        updatesTasks.forEach { $0.cancel() }
        updatesTasks = []
        if let breakpoints = runtime?.breakpoints {
            breakpoints.isPresented.withLock { $0 = false }
            Task { await breakpoints.resolveAll() }
        }
        if let sceneObserver {
            NotificationCenter.default.removeObserver(sceneObserver)
        }
        sceneObserver = nil
        controller?.collapse(animated: false)
        window?.isHidden = true
        window = nil
        controller = nil
        runtime = nil
        requestCount = 0
        hasPendingRequests = false
        hasActiveRules = false
        pendingBreakpoints = []
    }

    private func attach(to scene: UIWindowScene?) {
        guard let runtime, let scene else { return }
        if let window {
            if window.windowScene !== scene {
                window.windowScene = scene
            }
            return
        }

        let controller = FloatingBubbleController(runtime: runtime)
        let window = PassthroughWindow(windowScene: scene)
        window.windowLevel = .statusBar + 1
        // NetLens screens are always dark (ADR-030), whatever the host app uses.
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
        self.controller = controller
        renderBubble()
        if !pendingBreakpoints.isEmpty {
            controller.showBreakpoints(pendingBreakpoints)
        }
    }

    /// Transactions are throttled at 200 ms: the stream keeps only the newest snapshot while we sleep.
    private func observe(_ runtime: NetLensRuntime) {
        updatesTasks = [
            Task { [weak self] in
                for await snapshot in await runtime.store.updates() {
                    self?.requestCount = snapshot.count
                    self?.hasPendingRequests = snapshot.contains { !$0.isCompleted }
                    self?.renderBubble()
                    try? await Task.sleep(for: .milliseconds(200))
                }
            },
            Task { [weak self] in
                for await rules in await runtime.rules.updates() {
                    self?.hasActiveRules = rules.contains(where: \.isEnabled)
                    self?.renderBubble()
                }
            },
            Task { [weak self] in
                for await pending in await runtime.breakpoints.updates() {
                    self?.pendingBreakpoints = pending
                    self?.controller?.showBreakpoints(pending)
                }
            },
        ]
    }

    private func renderBubble() {
        controller?.bubble.count = requestCount
        controller?.bubble.isActive = hasPendingRequests
        controller?.bubble.showsActiveRuleIndicator = hasActiveRules
    }

    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
    }
}
