//
//  BreakpointEditorModal.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import Observation
import SwiftUI

@MainActor
@Observable
final class BreakpointEditorModel {
    private(set) var pending: [PendingBreakpoint] = []

    @ObservationIgnored private let queue: BreakpointQueue

    init(queue: BreakpointQueue) {
        self.queue = queue
    }

    var current: PendingBreakpoint? {
        pending.first
    }

    func update(_ pending: [PendingBreakpoint]) {
        self.pending = pending
    }

    func resolve(_ breakpoint: PendingBreakpoint, with payload: PendingBreakpoint.Payload) {
        pending.removeAll { $0.id == breakpoint.id }
        let resolution: BreakpointResolution = payload == breakpoint.payload ? .unchanged : .edited(payload)
        Task { [queue] in await queue.resolve(breakpoint.id, with: resolution) }
    }

    func resolveAll() {
        pending = []
        Task { [queue] in await queue.resolveAll() }
    }
}

struct BreakpointEditorModal: View {
    let model: BreakpointEditorModel

    var body: some View {
        NavigationStack {
            if let current = model.current {
                BreakpointForm(
                    breakpoint: current,
                    queued: model.pending.count - 1,
                    onContinue: { model.resolve(current, with: $0) },
                    onContinueAll: model.resolveAll
                )
                // The same transaction pauses twice when a rule stops on both request and response.
                .id("\(current.id)-\(current.isResponse)")
            }
        }
        .netLensStyle()
    }
}

private struct BreakpointForm: View {
    let breakpoint: PendingBreakpoint
    let queued: Int
    let onContinue: (PendingBreakpoint.Payload) -> Void
    let onContinueAll: () -> Void

    @State private var url: String
    @State private var method: String
    @State private var statusCode: String
    @State private var headers: [HeaderField]
    @State private var bodyDraft: BodyDraft

    init(
        breakpoint: PendingBreakpoint,
        queued: Int,
        onContinue: @escaping (PendingBreakpoint.Payload) -> Void,
        onContinueAll: @escaping () -> Void
    ) {
        self.breakpoint = breakpoint
        self.queued = queued
        self.onContinue = onContinue
        self.onContinueAll = onContinueAll

        switch breakpoint.payload {
        case .request(let request):
            _url = State(initialValue: request.url)
            _method = State(initialValue: request.method)
            _statusCode = State(initialValue: "")
            _headers = State(initialValue: HeaderField.fields(from: request.headers))
            _bodyDraft = State(initialValue: BodyDraft(request.body))
        case .response(let response):
            _url = State(initialValue: "")
            _method = State(initialValue: "")
            _statusCode = State(initialValue: "\(response.statusCode)")
            _headers = State(initialValue: HeaderField.fields(from: response.headers))
            _bodyDraft = State(initialValue: BodyDraft(response.body))
        }
    }

    private var contentType: String? {
        HeaderField.contentType(in: headers)
    }

    /// `nil` while the edits cannot be sent.
    private var payload: PendingBreakpoint.Payload? {
        guard bodyDraft.validationError(contentType: contentType) == nil else { return nil }
        let headers = HeaderField.dictionary(from: headers)

        switch breakpoint.payload {
        case .request:
            let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
            let method = method.trimmingCharacters(in: .whitespaces).uppercased()
            guard let parsed = URL(string: url), parsed.scheme != nil, parsed.host() != nil, !method.isEmpty else { return nil }
            return .request(EditableRequest(url: url, method: method, headers: headers, body: bodyDraft.data))
        case .response:
            guard let status = Int(statusCode.trimmingCharacters(in: .whitespaces)), (100...599).contains(status) else { return nil }
            return .response(EditableResponse(statusCode: status, headers: headers, body: bodyDraft.data))
        }
    }

    var body: some View {
        Form {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            MethodBadge(method: breakpoint.method)
                            Text(breakpoint.isResponse ? "Paused before delivering" : "Paused before sending")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(NetLensTheme.accent)
                            Spacer()
                            countdown
                        }
                        Text(breakpoint.url?.absoluteString ?? "—")
                            .font(.footnote.monospaced())
                            .lineLimit(3)
                        Text(queued > 0 ? "Rule: \(breakpoint.ruleName) · \(queued) more paused" : "Rule: \(breakpoint.ruleName)")
                            .font(.caption)
                            .foregroundStyle(NetLensTheme.secondaryText)
                    }
                }

                if breakpoint.isResponse {
                    Section("Status") {
                        TextField("200", text: $statusCode)
                            .keyboardType(.numberPad)
                    }
                } else {
                    Section("Request") {
                        TextField("URL", text: $url, axis: .vertical)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("Method", text: $method)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }

                KeyValueSection(fields: $headers)
                BodyEditorSection(draft: $bodyDraft, contentType: contentType)
            }
            .listRowBackground(NetLensTheme.surface)
        }
        .netLensBackground()
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                if queued > 0 {
                    Button("Continue All", action: onContinueAll)
                        .buttonStyle(OutlineActionStyle(color: NetLensTheme.accent))
                }
                Button("Continue") {
                    if let payload {
                        onContinue(payload)
                    }
                }
                .buttonStyle(PrimaryActionStyle())
                .disabled(payload == nil)
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .background { NetLensBackground() }
        }
        .navigationTitle("Breakpoint")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var countdown: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(breakpoint.deadline.timeIntervalSince(context.date).rounded(.up)))
            Label("\(remaining) s", systemImage: "timer")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(remaining <= 10 ? NetLensTheme.failureDot : NetLensTheme.coralText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(NetLensTheme.coral.opacity(0.14), in: .capsule)
                .accessibilityLabel("Continues unchanged in \(remaining) seconds")
        }
    }
}
