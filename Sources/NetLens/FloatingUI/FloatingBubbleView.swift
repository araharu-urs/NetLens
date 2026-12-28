//
//  FloatingBubbleView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import UIKit

final class FloatingBubbleView: UIView {
    static let diameter: CGFloat = 52

    var count = 0 {
        didSet { updateBadge() }
    }

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            updatePulse()
        }
    }

    var showsActiveRuleIndicator = false {
        didSet { ruleRing.isHidden = !showsActiveRuleIndicator }
    }

    private let disc = UIView()
    private let icon = UIImageView(image: UIImage(systemName: "network"))
    private let badge = UILabel()
    private let pulse = CAShapeLayer()
    private let ruleRing = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: frame.origin, size: CGSize(width: Self.diameter, height: Self.diameter)))
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func badgeText(for count: Int) -> String? {
        switch count {
        case ...0: nil
        case 1...99: "\(count)"
        default: "99+"
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let circle = UIBezierPath(ovalIn: bounds).cgPath
        disc.frame = bounds
        disc.layer.cornerRadius = bounds.width / 2
        pulse.frame = bounds
        pulse.path = circle
        ruleRing.frame = bounds
        ruleRing.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5)).cgPath
        layer.shadowPath = circle
        icon.center = CGPoint(x: bounds.midX, y: bounds.midY)

        let badgeSize = badge.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 18))
        let badgeWidth = max(18, badgeSize.width + 10)
        badge.frame = CGRect(x: bounds.maxX - badgeWidth + 4, y: -4, width: badgeWidth, height: 18)
    }

    private func setUp() {
        isAccessibilityElement = true
        accessibilityLabel = "NetLens"
        accessibilityTraits = .button

        layer.shadowColor = NetLensTheme.Bubble.accent.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 9
        layer.shadowOffset = .zero

        pulse.fillColor = NetLensTheme.Bubble.accent.withAlphaComponent(0.35).cgColor
        pulse.opacity = 0
        layer.addSublayer(pulse)

        disc.backgroundColor = NetLensTheme.Bubble.fill
        disc.layer.borderColor = NetLensTheme.Bubble.border.cgColor
        disc.layer.borderWidth = 1
        addSubview(disc)

        icon.tintColor = NetLensTheme.Bubble.accent
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        icon.sizeToFit()
        addSubview(icon)

        ruleRing.fillColor = UIColor.clear.cgColor
        ruleRing.strokeColor = NetLensTheme.Bubble.coral.cgColor
        ruleRing.lineWidth = 3
        ruleRing.isHidden = true
        layer.addSublayer(ruleRing)

        badge.font = .systemFont(ofSize: 11, weight: .bold)
        badge.textColor = NetLensTheme.Bubble.onAccent
        badge.textAlignment = .center
        badge.backgroundColor = NetLensTheme.Bubble.accent
        badge.layer.cornerRadius = 9
        badge.clipsToBounds = true
        addSubview(badge)

        updateBadge()
    }

    private func updateBadge() {
        let text = Self.badgeText(for: count)
        badge.text = text
        badge.isHidden = text == nil
        accessibilityValue = "\(count) requests"
        setNeedsLayout()
    }

    private func updatePulse() {
        guard isActive else {
            pulse.removeAllAnimations()
            return
        }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 1.45
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 1
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        // Otherwise Core Animation drops it when the app goes to the background.
        group.isRemovedOnCompletion = false
        pulse.add(group, forKey: "pulse")
    }
}
