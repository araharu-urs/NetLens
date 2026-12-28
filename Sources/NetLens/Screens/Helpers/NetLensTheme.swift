//
//  NetLensTheme.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 29/12/26.
//

import SwiftUI
import UIKit

/// The inspector always renders dark with the palette of the NetLens artwork (ADR-030).
enum NetLensTheme {
    static let background = Color(hex: 0x0F1621)
    static let surface = Color(hex: 0x182130)
    static let codeSurface = Color(hex: 0x121A26)
    static let border = Color(hex: 0x2A3647)
    static let separator = Color(hex: 0x243041)
    static let secondaryText = Color(hex: 0x93A1B4)

    static let accent = Color(uiColor: Bubble.accent)
    static let onAccent = Color(uiColor: Bubble.onAccent)
    static let coral = Color(uiColor: Bubble.coral)
    static let coralText = Color(hex: 0xFF9A85)

    static let success = Color(hex: 0x16803F)
    static let failure = Color(hex: 0xC2352B)
    static let successDot = Color(hex: 0x34C771)
    static let failureDot = Color(hex: 0xFF5A4E)

    /// The floating bubble is UIKit, so it reads the same palette as `UIColor`.
    enum Bubble {
        static let accent = UIColor(hex: 0x3FB8F0)
        static let onAccent = UIColor(hex: 0x08131F)
        static let coral = UIColor(hex: 0xFF6B57)
        static let fill = UIColor(hex: 0x121A26)
        static let border = UIColor(hex: 0x2E3A4B)
    }

    enum JSON {
        static let key = UIColor(hex: 0x7CCBF5)
        static let string = UIColor(hex: 0xFFA48F)
        static let number = UIColor(hex: 0xC9B3FF)
        static let literal = UIColor(hex: 0xFFC56B)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Navy ground with the faint technical grid of the artwork.
struct NetLensBackground: View {
    var body: some View {
        NetLensTheme.background
            .overlay {
                Canvas { context, size in
                    var grid = Path()
                    for x in stride(from: 0, through: size.width, by: 48) {
                        grid.addRect(CGRect(x: x, y: 0, width: 1, height: size.height))
                    }
                    for y in stride(from: 0, through: size.height, by: 48) {
                        grid.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                    }
                    context.fill(grid, with: .color(Color(hex: 0x8CA5C8).opacity(0.06)))
                }
            }
            .ignoresSafeArea()
    }
}

extension View {
    /// For lists and forms: drops the system grouped background in favor of the NetLens one.
    func netLensBackground() -> some View {
        scrollContentBackground(.hidden)
            .background { NetLensBackground() }
    }

    func netLensCard() -> some View {
        background(NetLensTheme.surface, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(NetLensTheme.border)
            }
    }

    func netLensStyle() -> some View {
        tint(NetLensTheme.accent)
    }
}

struct PrimaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(NetLensTheme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(NetLensTheme.accent, in: .rect(cornerRadius: 14))
            .shadow(color: NetLensTheme.accent.opacity(0.35), radius: 9)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct OutlineActionStyle: ButtonStyle {
    var color = NetLensTheme.coralText

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 50)
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(color.opacity(0.6))
            }
            .contentShape(.rect(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The two linked globes of the NetLens icon: requests in blue, responses in coral.
struct NetLensMark: View {
    var body: some View {
        HStack(spacing: 0) {
            globe(NetLensTheme.accent)
            globe(NetLensTheme.coral)
        }
        .frame(width: 44, height: 24)
        .shadow(color: NetLensTheme.accent.opacity(0.45), radius: 5)
        .accessibilityHidden(true)
    }

    private func globe(_ color: Color) -> some View {
        ZStack {
            Circle().stroke(color, lineWidth: 1.6)
            Ellipse().stroke(color, lineWidth: 1.6).padding(.horizontal, 6)
            Rectangle().fill(color).frame(height: 1.6)
        }
    }
}
