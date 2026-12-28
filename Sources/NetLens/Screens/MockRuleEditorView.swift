//
//  MockRuleEditorView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import SwiftUI

struct MockRuleDraft: Identifiable {
    enum Kind: String, CaseIterable, Identifiable {
        case mock = "Mock"
        case breakpoint = "Breakpoint"

        var id: Self { self }

        func ruleKind(phase: MockRule.BreakpointPhase) -> MockRule.Kind {
            self == .mock ? .mock : .breakpoint(phase: phase)
        }
    }

    static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    let id: UUID
    let isNew: Bool
    var name: String
    var kind: Kind
    var phase: MockRule.BreakpointPhase
    var matchKind: URLMatch.Kind
    var pattern: String
    var queryItems: [HeaderField]
    /// Empty matches any method.
    var method: String
    var isEnabled: Bool
    var statusCode: String
    /// Empty uses the configured default latency.
    var latencyMilliseconds: String
    var headers: [HeaderField]
    var body: BodyDraft

    init(rule: MockRule, isNew: Bool = false) {
        id = rule.id
        self.isNew = isNew
        name = rule.name
        kind = rule.kind == .mock ? .mock : .breakpoint
        phase = rule.breakpointPhase ?? .response
        matchKind = rule.match.kind
        pattern = rule.match.pattern
        queryItems = rule.match.queryItems.map { HeaderField(name: $0.name, value: $0.value) }
        method = rule.method?.rawValue ?? ""
        isEnabled = rule.isEnabled
        statusCode = "\(rule.response.statusCode)"
        latencyMilliseconds = rule.latency.map { "\(Int(($0 * 1000).rounded()))" } ?? ""
        headers = HeaderField.fields(from: rule.response.headers)
        body = BodyDraft(rule.response.body)
    }

    init(kind: Kind) {
        self.init(rule: MockRule(name: "", kind: kind.ruleKind(phase: .response), match: URLMatch(kind: .exact, pattern: "")), isNew: true)
    }

    init(transaction: HTTPTransaction, kind: Kind) {
        var rule = MockRule(
            name: "\(transaction.request.method.rawValue) \(transaction.displayPath)",
            kind: kind.ruleKind(phase: .response),
            match: URLMatch(kind: .exact, pattern: transaction.request.url.map(URLMatch.target) ?? ""),
            method: transaction.request.method
        )
        if let response = transaction.response {
            rule.response = MockResponse(
                statusCode: response.statusCode,
                headers: HTTPURLResponse.withoutEncodingHeaders(response.headers),
                body: response.body.data ?? Data()
            )
        }
        self.init(rule: rule, isNew: true)
    }

    var contentType: String? {
        HeaderField.contentType(in: headers)
    }

    private var matchedQueryItems: [URLMatch.QueryItem] {
        queryItems.compactMap { field in
            let name = field.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : URLMatch.QueryItem(name: name, value: field.value)
        }
    }

    /// `nil` while the draft cannot be saved.
    var rule: MockRule? {
        let pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return nil }

        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var rule = MockRule(
            id: id,
            name: name.isEmpty ? pattern : name,
            kind: kind.ruleKind(phase: phase),
            match: URLMatch(kind: matchKind, pattern: pattern, queryItems: matchedQueryItems),
            method: method.isEmpty ? nil : HTTPMethodType(rawValue: method),
            isEnabled: isEnabled
        )

        let status = Int(statusCode.trimmingCharacters(in: .whitespaces))
        let latency = latencyMilliseconds.trimmingCharacters(in: .whitespaces)
        if kind == .mock {
            guard let status, (100...599).contains(status), body.validationError(contentType: contentType) == nil else { return nil }
            if !latency.isEmpty {
                guard let milliseconds = Int(latency), milliseconds >= 0 else { return nil }
                rule.latency = Double(milliseconds) / 1000
            }
        }
        rule.response = MockResponse(
            statusCode: status ?? 200,
            headers: HeaderField.dictionary(from: headers),
            body: body.data
        )
        return rule
    }
}

struct MockRuleEditorView: View {
    let onSave: (MockRule) -> Void

    @State private var draft: MockRuleDraft
    @Environment(\.dismiss) private var dismiss

    init(draft: MockRuleDraft, onSave: @escaping (MockRule) -> Void) {
        _draft = State(initialValue: draft)
        self.onSave = onSave
    }

    private var methods: [String] {
        MockRuleDraft.methods.contains(draft.method) || draft.method.isEmpty
            ? MockRuleDraft.methods
            : MockRuleDraft.methods + [draft.method]
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Name", text: $draft.name)
                        Picker("Type", selection: $draft.kind) {
                            ForEach(MockRuleDraft.Kind.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Enabled", isOn: $draft.isEnabled)
                    }

                    Section {
                        Picker("Match", selection: $draft.matchKind) {
                            Text("Exact").tag(URLMatch.Kind.exact)
                            Text("Contains").tag(URLMatch.Kind.contains)
                            Text("Wildcard").tag(URLMatch.Kind.wildcard)
                        }
                        TextField("api.example.com/users/*", text: $draft.pattern, axis: .vertical)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Picker("Method", selection: $draft.method) {
                            Text("Any").tag("")
                            ForEach(methods, id: \.self) { method in
                                Text(method).tag(method)
                            }
                        }
                    } header: {
                        Text("Request Match")
                    } footer: {
                        Text("Compared against host and path. In wildcard mode, * matches within a single path segment.")
                    }

                    KeyValueSection(
                        title: "Required Query Items",
                        addTitle: "Add Query Item",
                        valuePrompt: "Value (* matches any)",
                        fields: $draft.queryItems
                    )

                    switch draft.kind {
                    case .breakpoint:
                        Section {
                            Picker("Pause On", selection: $draft.phase) {
                                Text("Request").tag(MockRule.BreakpointPhase.request)
                                Text("Response").tag(MockRule.BreakpointPhase.response)
                                Text("Both").tag(MockRule.BreakpointPhase.both)
                            }
                        } footer: {
                            Text("If nobody continues it, a paused request resumes unchanged after the configured timeout.")
                        }
                    case .mock:
                        Section("Response") {
                            LabeledContent("Status") {
                                TextField("200", text: $draft.statusCode)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                            }
                            LabeledContent("Latency (ms)") {
                                TextField("Default", text: $draft.latencyMilliseconds)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        KeyValueSection(fields: $draft.headers)
                        BodyEditorSection(draft: $draft.body, contentType: draft.contentType)
                    }
                }
                .listRowBackground(NetLensTheme.surface)
            }
            .netLensBackground()
            .navigationTitle(draft.isNew ? "New Rule" : "Edit Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let rule = draft.rule else { return }
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(draft.rule == nil)
                }
            }
        }
        .netLensStyle()
    }
}
