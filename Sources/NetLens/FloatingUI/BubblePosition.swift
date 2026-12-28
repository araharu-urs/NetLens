//
//  BubblePosition.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import UIKit

struct BubblePosition: Codable, Equatable {
    enum Side: String, Codable {
        case left
        case right
    }

    static let storageKey = "NetLens.bubblePosition"

    var side: Side
    /// 0 is the top of the safe area, 1 the bottom.
    var relativeY: Double

    init(side: Side = .right, relativeY: Double = 0.5) {
        self.side = side
        self.relativeY = min(max(relativeY, 0), 1)
    }

    init(center: CGPoint, size: CGSize, in bounds: CGRect, safeArea: UIEdgeInsets, margin: CGFloat) {
        let range = Self.verticalRange(for: size, in: bounds, safeArea: safeArea, margin: margin)
        let span = range.upperBound - range.lowerBound
        let originY = center.y - size.height / 2
        self.init(
            side: center.x < bounds.midX ? .left : .right,
            relativeY: span > 0 ? (originY - range.lowerBound) / span : 0.5
        )
    }

    func frame(for size: CGSize, in bounds: CGRect, safeArea: UIEdgeInsets, margin: CGFloat) -> CGRect {
        let range = Self.verticalRange(for: size, in: bounds, safeArea: safeArea, margin: margin)
        let x = switch side {
        case .left: bounds.minX + safeArea.left + margin
        case .right: bounds.maxX - safeArea.right - margin - size.width
        }
        let y = range.lowerBound + (range.upperBound - range.lowerBound) * relativeY
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    static func load(from defaults: UserDefaults) -> BubblePosition {
        guard let data = defaults.data(forKey: storageKey),
              let position = try? JSONDecoder().decode(BubblePosition.self, from: data)
        else { return BubblePosition() }
        return position
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func verticalRange(
        for size: CGSize,
        in bounds: CGRect,
        safeArea: UIEdgeInsets,
        margin: CGFloat
    ) -> ClosedRange<CGFloat> {
        let lower = bounds.minY + safeArea.top + margin
        let upper = max(lower, bounds.maxY - safeArea.bottom - margin - size.height)
        return lower...upper
    }
}
