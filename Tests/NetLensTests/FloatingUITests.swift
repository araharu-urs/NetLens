//
//  FloatingUITests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import Testing
import UIKit
@testable import NetLens

struct BubblePositionTests {
    let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
    let safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    let size = CGSize(width: 52, height: 52)

    @Test func defaultsToRightEdgeAtMidHeight() {
        let frame = BubblePosition().frame(for: size, in: bounds, safeArea: safeArea, margin: 8)

        #expect(frame.maxX == bounds.maxX - 8)
        let top = safeArea.top + 8
        let bottom = bounds.maxY - safeArea.bottom - 8 - size.height
        #expect(frame.minY == top + (bottom - top) / 2)
    }

    @Test(arguments: [
        (CGPoint(x: 100, y: 400), BubblePosition.Side.left),
        (CGPoint(x: 194, y: 400), .left),
        (CGPoint(x: 196, y: 400), .right),
        (CGPoint(x: 380, y: 400), .right),
    ])
    func snapsToNearestHorizontalEdge(center: CGPoint, side: BubblePosition.Side) {
        let position = BubblePosition(center: center, size: size, in: bounds, safeArea: safeArea, margin: 8)
        #expect(position.side == side)
    }

    @Test func staysInsideSafeAreaWhenDroppedOutside() {
        let top = BubblePosition(center: CGPoint(x: 50, y: 0), size: size, in: bounds, safeArea: safeArea, margin: 8)
        let bottom = BubblePosition(center: CGPoint(x: 50, y: 844), size: size, in: bounds, safeArea: safeArea, margin: 8)

        #expect(top.frame(for: size, in: bounds, safeArea: safeArea, margin: 8).minY == safeArea.top + 8)
        #expect(bottom.frame(for: size, in: bounds, safeArea: safeArea, margin: 8).maxY == bounds.maxY - safeArea.bottom - 8)
    }

    @Test func keepsRelativeHeightAcrossRotation() {
        let position = BubblePosition(side: .left, relativeY: 0.25)
        let landscape = CGRect(x: 0, y: 0, width: 844, height: 390)
        let insets = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)

        let frame = position.frame(for: size, in: landscape, safeArea: insets, margin: 8)
        #expect(frame.minX == insets.left + 8)
        #expect(frame.minY == 8 + (landscape.maxY - insets.bottom - 8 - size.height - 8) * 0.25)
    }

    @Test func persistsAcrossLaunches() throws {
        let suite = "NetLensTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(BubblePosition.load(from: defaults) == BubblePosition())

        BubblePosition(side: .left, relativeY: 0.8).save(to: defaults)
        #expect(BubblePosition.load(from: defaults) == BubblePosition(side: .left, relativeY: 0.8))
    }
}

@MainActor
struct FloatingBubbleTests {
    @Test(arguments: [(0, nil), (1, "1"), (99, "99"), (100, "99+"), (150, "99+")] as [(Int, String?)])
    func badgeText(count: Int, expected: String?) {
        #expect(FloatingBubbleView.badgeText(for: count) == expected)
    }

    @Test func passthroughWindowOnlyCapturesTheBubble() {
        let controller = UIViewController()
        let bubble = UIView(frame: CGRect(x: 300, y: 400, width: 52, height: 52))
        controller.view.addSubview(bubble)

        let window = PassthroughWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.frame = window.bounds
        defer { window.isHidden = true }

        #expect(window.hitTest(CGPoint(x: 100, y: 100), with: nil) == nil)
        #expect(window.hitTest(CGPoint(x: 320, y: 420), with: nil) === bubble)
    }

    @Test func statusBarFollowsTheVisibleHostWindow() {
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        host.rootViewController = UIViewController()
        host.isHidden = false
        let hidden = UIWindow(frame: host.frame)
        hidden.rootViewController = UIViewController()
        let overlay = PassthroughWindow(frame: host.frame)
        overlay.rootViewController = FloatingBubbleController(runtime: NetLensRuntime(configuration: .init()))
        overlay.isHidden = false
        defer {
            host.isHidden = true
            overlay.isHidden = true
        }

        let source = FloatingBubbleController.hostStatusBarController(in: [host, hidden, overlay])
        #expect(source === host.rootViewController)
        #expect(FloatingBubbleController.hostStatusBarController(in: [overlay]) == nil)
    }
}
