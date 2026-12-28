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
            HStack(spacing: 4) {
                Text(summary)
                    .font(.caption.monospaced())
                    .foregroundStyle(NetLensTheme.secondaryText)
                Spacer()
                Group {
                    Button("Search", systemImage: "magnifyingglass") {
                        findRequests += 1
                    }
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = rendered?.text.string
                    }
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                if let onGenerateCodable {
                    Button("Codable", systemImage: "curlybraces", action: onGenerateCodable)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(NetLensTheme.accent.opacity(0.14), in: .capsule)
                }
            }
            .disabled(rendered == nil)
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 2)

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
