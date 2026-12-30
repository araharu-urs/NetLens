//
//  EditorFields.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import SwiftUI
import UIKit

struct HeaderField: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var value: String

    static func fields(from headers: [String: String]) -> [HeaderField] {
        headers.sortedByName.map { HeaderField(name: $0.key, value: $0.value) }
    }

    static func dictionary(from fields: [HeaderField]) -> [String: String] {
        fields.reduce(into: [:]) { result, field in
            let name = field.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                result[name] = field.value
            }
        }
    }

    static func contentType(in fields: [HeaderField]) -> String? {
        fields.first { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
    }
}

/// Text bodies are edited as text; anything that is not UTF-8 is kept as-is unless replaced.
struct BodyDraft: Equatable {
    var text: String
    var binary: Data?

    init(_ data: Data) {
        if let text = String(data: data, encoding: .utf8) {
            self.text = text
            binary = nil
        } else {
            text = ""
            binary = data
        }
    }

    var data: Data {
        binary ?? Data(text.utf8)
    }

    private var isValidJSON: Bool {
        Data(text.utf8).isValidJSON
    }

    var isFormattable: Bool {
        binary == nil && isValidJSON
    }

    func validationError(contentType: String?) -> String? {
        guard binary == nil,
              contentType?.lowercased().contains("json") == true,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !isValidJSON
        else { return nil }
        return "The body is not valid JSON."
    }

    mutating func format() {
        guard isFormattable else { return }
        text = JSONHighlighter.format(Data(text.utf8)).text
    }
}

/// Editable name/value rows, used for headers and for a rule's query items.
struct KeyValueSection: View {
    var title = "Headers"
    var addTitle = "Add Header"
    var valuePrompt = "Value"
    @Binding var fields: [HeaderField]

    var body: some View {
        Section(title) {
            ForEach($fields) { $field in
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Name", text: $field.name)
                        .font(.footnote.weight(.semibold))
                    TextField(valuePrompt, text: $field.value, axis: .vertical)
                        .font(.footnote.monospaced())
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            .onDelete { offsets in
                let ids = Set(offsets.map { fields[$0].id })
                fields.removeAll { ids.contains($0.id) }
            }

            Button(addTitle, systemImage: "plus") {
                fields.append(HeaderField(name: "", value: ""))
            }
        }
    }
}

struct BodyEditorSection: View {
    @Binding var draft: BodyDraft
    let contentType: String?

    @State private var findRequests = 0

    private var summary: String {
        let size = Data(draft.text.utf8).count.formatted(.byteCount(style: .file, spellsOutZero: false))
        return "\(draft.isFormattable ? "JSON" : "Text") · \(size)"
    }

    var body: some View {
        Section {
            if let binary = draft.binary {
                LabeledContent("Binary Body", value: binary.count.formatted(.byteCount(style: .file, spellsOutZero: false)))
                Button("Replace with Text", role: .destructive) {
                    draft = BodyDraft(Data())
                }
            } else {
                VStack(spacing: 0) {
                    BodyToolbar(summary: summary, onSearch: { findRequests += 1 }, onCopy: {
                        UIPasteboard.general.string = draft.text
                    }) {
                        Button("Format", systemImage: "text.alignleft") {
                            draft.format()
                        }
                        .buttonStyle(PillActionStyle())
                        .disabled(!draft.isFormattable)
                    }
                    .buttonStyle(.borderless)

                    NetLensTheme.separator.frame(height: 1)

                    CodeEditorView(text: $draft.text, findRequests: findRequests)
                        .frame(minHeight: 440)
                }
                .listRowInsets(EdgeInsets())
            }
        } header: {
            Text("Body")
        } footer: {
            if let error = draft.validationError(contentType: contentType) {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
        }
    }
}

/// UITextView instead of TextEditor so smart quotes and dashes never corrupt JSON.
struct CodeEditorView: UIViewRepresentable {
    @Binding var text: String
    var findRequests = 0

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.isFindInteractionEnabled = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text {
            view.text = text
        }
        if context.coordinator.findRequests != findRequests {
            context.coordinator.findRequests = findRequests
            // An editable text view only shows the find bar while it is first responder.
            view.becomeFirstResponder()
            view.findInteraction?.presentFindNavigator(showingReplace: true)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var findRequests = 0

        init(text: Binding<String>) {
            self.text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}
