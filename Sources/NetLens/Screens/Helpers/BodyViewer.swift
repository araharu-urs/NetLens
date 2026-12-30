//
//  BodyViewer.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import SwiftUI
import UIKit

struct BodyViewer: View {
    let data: Data
    let contentType: String?
    var onGenerateCodable: (() -> Void)?

    @State private var rendered: RenderedBody?
    @State private var findRequests = 0

    var body: some View {
        VStack(spacing: 0) {
            BodyToolbar(summary: summary, onSearch: { findRequests += 1 }, onCopy: {
                UIPasteboard.general.string = rendered?.text.string
            }) {
                if let onGenerateCodable {
                    Button("Codable", systemImage: "curlybraces", action: onGenerateCodable)
                        .buttonStyle(PillActionStyle())
                }
            }
            .disabled(rendered == nil)

            NetLensTheme.separator.frame(height: 1)

            if let rendered {
                BodyTextView(text: rendered.text, findRequests: findRequests)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: data) {
            rendered = await BodyRenderer.render(data, contentType: contentType)
        }
    }

    private var summary: String {
        let size = data.count.formatted(.byteCount(style: .file, spellsOutZero: false))
        let kind = switch rendered?.kind {
        case .json: "JSON"
        case .form: "Form"
        case .text: "Text"
        case .binary: "Binary"
        case nil: "…"
        }
        return "\(kind) · \(size)"
    }
}

/// The "JSON · 6 kB" bar with search and copy, shared by the body viewer and the rule editor.
struct BodyToolbar<Accessory: View>: View {
    let summary: String
    let onSearch: () -> Void
    let onCopy: () -> Void
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 4) {
            Text(summary)
                .font(.caption.monospaced())
                .foregroundStyle(NetLensTheme.secondaryText)
            Spacer()
            Group {
                Button("Search", systemImage: "magnifyingglass", action: onSearch)
                Button("Copy", systemImage: "doc.on.doc", action: onCopy)
            }
            .labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44)
            accessory
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
    }
}

struct PillActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(NetLensTheme.accent)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(NetLensTheme.accent.opacity(0.14), in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

struct BodyTextView: UIViewRepresentable {
    let text: NSAttributedString
    let findRequests: Int

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isFindInteractionEnabled = true
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if context.coordinator.text !== text {
            context.coordinator.text = text
            view.attributedText = text
        }
        if context.coordinator.findRequests != findRequests {
            context.coordinator.findRequests = findRequests
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var text: NSAttributedString?
        var findRequests = 0
    }
}
