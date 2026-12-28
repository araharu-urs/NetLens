//
//  FloatingBubbleController.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import SwiftUI
import UIKit

final class FloatingBubbleController: UIViewController {
    let bubble = FloatingBubbleView()

    var isExpanded: Bool {
        inspector != nil
    }

    private static let margin: CGFloat = 8

    private let defaults: UserDefaults
    private let model: InspectorModel
    private let breakpointModel: BreakpointEditorModel
    private var position: BubblePosition
    private var isDragging = false
    private var inspector: UIHostingController<InspectorRootView>?
    private var breakpointEditor: UIHostingController<BreakpointEditorModal>?
    private weak var previousKeyWindow: UIWindow?

    init(runtime: NetLensRuntime, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        model = InspectorModel(
            store: runtime.store,
            engine: runtime.rules,
            sensitiveHeaders: runtime.configuration.sensitiveHeaders
        )
        breakpointModel = BreakpointEditorModel(queue: runtime.breakpoints)
        position = BubblePosition.load(from: defaults)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Our window sits above the status bar, so while collapsed we defer its appearance to the host app.
    override var childForStatusBarStyle: UIViewController? {
        statusBarSource
    }

    override var childForStatusBarHidden: UIViewController? {
        statusBarSource
    }

    private var statusBarSource: UIViewController? {
        breakpointEditor ?? inspector ?? Self.hostStatusBarController(in: view.window?.windowScene?.windows ?? [])
    }

    static func hostStatusBarController(in windows: [UIWindow]) -> UIViewController? {
        let hostWindows = windows.filter { !($0 is PassthroughWindow) && !$0.isHidden }
        guard var top = (hostWindows.first { $0.isKeyWindow } ?? hostWindows.last)?.rootViewController else {
            return nil
        }
        while let presented = top.presentedViewController,
              presented.modalPresentationStyle == .fullScreen || presented.modalPresentationCapturesStatusBarAppearance {
            top = presented
        }
        return top
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(bubble)
        bubble.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan)))
        bubble.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(expand)))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !isDragging else { return }
        bubble.frame = restingFrame()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            isDragging = true
        case .changed:
            let translation = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let bounds = view.bounds.insetBy(dx: bubble.bounds.width / 2, dy: bubble.bounds.height / 2)
            bubble.center = CGPoint(
                x: min(max(bubble.center.x + translation.x, bounds.minX), bounds.maxX),
                y: min(max(bubble.center.y + translation.y, bounds.minY), bounds.maxY)
            )
        case .ended, .cancelled, .failed:
            isDragging = false
            position = BubblePosition(
                center: bubble.center,
                size: bubble.bounds.size,
                in: view.bounds,
                safeArea: view.safeAreaInsets,
                margin: Self.margin
            )
            position.save(to: defaults)
            snapToEdge()
        default:
            break
        }
    }

    @objc private func expand() {
        guard inspector == nil else { return }

        model.start()
        let hosting = UIHostingController(rootView: InspectorRootView(model: model) { [weak self] in
            self?.collapse()
        })
        embed(hosting)
        inspector = hosting

        becomeKey()
        setNeedsStatusBarAppearanceUpdate()

        hosting.view.transform = transformTowardsBubble()
        hosting.view.alpha = 0
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            hosting.view.transform = .identity
            hosting.view.alpha = 1
            self.bubble.alpha = 0
        }
    }

    func collapse(animated: Bool = true) {
        guard let hosting = inspector else { return }
        inspector = nil
        model.stop()
        if breakpointEditor == nil {
            restoreKey()
        }
        setNeedsStatusBarAppearanceUpdate()

        guard animated else {
            bubble.alpha = 1
            remove(hosting)
            return
        }
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn) {
            hosting.view.transform = self.transformTowardsBubble()
            hosting.view.alpha = 0
            self.bubble.alpha = 1
        } completion: { _ in
            self.remove(hosting)
        }
    }

    /// Paused requests take over the screen until every one of them is continued or times out.
    func showBreakpoints(_ pending: [PendingBreakpoint]) {
        breakpointModel.update(pending)
        if pending.isEmpty {
            dismissBreakpointEditor()
        } else {
            presentBreakpointEditor()
        }
    }

    private func presentBreakpointEditor() {
        guard breakpointEditor == nil else { return }

        let hosting = UIHostingController(rootView: BreakpointEditorModal(model: breakpointModel))
        embed(hosting)
        breakpointEditor = hosting

        becomeKey()
        setNeedsStatusBarAppearanceUpdate()

        hosting.view.transform = CGAffineTransform(translationX: 0, y: view.bounds.height)
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            hosting.view.transform = .identity
        }
    }

    private func dismissBreakpointEditor() {
        guard let hosting = breakpointEditor else { return }
        breakpointEditor = nil
        hosting.view.endEditing(true)
        if inspector == nil {
            restoreKey()
        }
        setNeedsStatusBarAppearanceUpdate()

        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn) {
            hosting.view.transform = CGAffineTransform(translationX: 0, y: self.view.bounds.height)
        } completion: { _ in
            self.remove(hosting)
        }
    }

    private func embed(_ child: UIViewController) {
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }

    private func remove(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }

    private func becomeKey() {
        guard let window = view.window, !window.isKeyWindow else { return }
        previousKeyWindow = window.windowScene?.keyWindow
        window.makeKey()
    }

    private func restoreKey() {
        previousKeyWindow?.makeKey()
        previousKeyWindow = nil
    }

    private func snapToEdge() {
        let target = restingFrame()
        UIView.animate(
            withDuration: 0.5,
            delay: 0,
            usingSpringWithDamping: 0.75,
            initialSpringVelocity: 0.5,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.bubble.frame = target
        }
    }

    private func restingFrame() -> CGRect {
        position.frame(
            for: CGSize(width: FloatingBubbleView.diameter, height: FloatingBubbleView.diameter),
            in: view.bounds,
            safeArea: view.safeAreaInsets,
            margin: Self.margin
        )
    }

    private func transformTowardsBubble() -> CGAffineTransform {
        CGAffineTransform(
            translationX: bubble.center.x - view.bounds.midX,
            y: bubble.center.y - view.bounds.midY
        )
        .scaledBy(x: 0.1, y: 0.1)
    }
}
