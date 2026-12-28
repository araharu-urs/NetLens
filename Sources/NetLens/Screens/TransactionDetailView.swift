//
//  TransactionDetailView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import SwiftUI
import UIKit

struct TransactionDetailView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case response = "Response"
        case request = "Request"
        case headers = "Headers"

        var id: Self { self }
    }

    let model: InspectorModel
    let id: UUID

    @State private var tab = Tab.response
    @State private var confirmsRawCURL = false
    @State private var ruleDraft: MockRuleDraft?
    @State private var showsCodable = false

    var body: some View {
        if let transaction = model.transaction(id: id) {
            content(transaction)
        } else {
            ContentUnavailableView(
                "Request No Longer Available",
                systemImage: "clock.arrow.circlepath",
                description: Text("It was removed from the history.")
            )
        }
    }

    private func content(_ transaction: HTTPTransaction) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                DetailHeader(transaction: transaction)
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal)

            Group {
                switch tab {
                case .response:
                    ResponseSection(transaction: transaction) {
                        showsCodable = true
                    }
                case .request:
                    RequestSection(request: transaction.request)
                case .headers:
                    HeadersSection(transaction: transaction, sensitiveHeaders: model.sensitiveHeaders)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { NetLensBackground() }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Button("Mock This Request", systemImage: "theatermasks") {
                    ruleDraft = MockRuleDraft(transaction: transaction, kind: .mock)
                }
                .buttonStyle(PrimaryActionStyle())
                Button("Add Breakpoint", systemImage: "pause.circle") {
                    ruleDraft = MockRuleDraft(transaction: transaction, kind: .breakpoint)
                }
                .buttonStyle(OutlineActionStyle())
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .background { NetLensBackground() }
        }
        .navigationTitle(transaction.request.method.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                actions(for: transaction)
            }
        }
        .confirmationDialog("Copy cURL with real header values?", isPresented: $confirmsRawCURL, titleVisibility: .visible) {
            Button("Copy with Secrets", role: .destructive) {
                copyCURL(for: transaction, redacted: false)
            }
        } message: {
            Text("Tokens, cookies and API keys will be copied in plain text.")
        }
        .sheet(item: $ruleDraft) { draft in
            MockRuleEditorView(draft: draft, onSave: model.saveRule)
        }
        .sheet(isPresented: $showsCodable) {
            if let data = transaction.codableSource {
                CodableGeneratorView(data: data, suggestedName: transaction.suggestedTypeName)
            }
        }
    }

    private func actions(for transaction: HTTPTransaction) -> some View {
        Menu("Actions", systemImage: "ellipsis.circle") {
            Section {
                Button("Copy URL", systemImage: "link") {
                    UIPasteboard.general.string = transaction.request.url?.absoluteString
                }
                Button("Copy cURL", systemImage: "terminal") {
                    copyCURL(for: transaction, redacted: true)
                }
                Button("Copy cURL with Secrets", systemImage: "key") {
                    confirmsRawCURL = true
                }
            }
            Section {
                Button("Generate Codable", systemImage: "curlybraces") {
                    showsCodable = true
                }
                .disabled(transaction.codableSource == nil)
            }
        }
    }

    private func copyCURL(for transaction: HTTPTransaction, redacted: Bool) {
        UIPasteboard.general.string = CURLGenerator.command(
            for: transaction.request,
            sensitiveHeaders: model.sensitiveHeaders,
            redactsSensitiveHeaders: redacted
        )
    }
}

private struct DetailHeader: View {
    let transaction: HTTPTransaction

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MethodBadge(method: transaction.request.method)
                StatusPill(transaction: transaction)
                Spacer()
                Text([transaction.durationText, transaction.responseSizeText].compactMap(\.self).joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(NetLensTheme.secondaryText)
            }

            Text(transaction.request.url?.absoluteString ?? "—")
                .font(.footnote.monospaced())
                .lineLimit(4)
                .textSelection(.enabled)

            Text(transaction.startDate, format: .dateTime.hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(NetLensTheme.secondaryText)

            if let error = transaction.errorDescription {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(NetLensTheme.failureDot)
            }

            Group {
                if let symbol = transaction.source.symbolName {
                    Label(transaction.source.summary, systemImage: symbol)
                        .foregroundStyle(transaction.source.tint)
                }
                if let operation = transaction.graphQLOperation {
                    Label("GraphQL: \(operation)", systemImage: "point.3.connected.trianglepath.dotted")
                        .foregroundStyle(NetLensTheme.secondaryText)
                }
                if let duplicate = transaction.duplicate {
                    Label(
                        "Duplicate of a request sent \(Int((duplicate.interval * 1000).rounded())) ms earlier",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                }
                if transaction.breakpointTimedOut {
                    Label("A breakpoint timed out and let it through unchanged", systemImage: "timer")
                        .foregroundStyle(.orange)
                }
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .netLensCard()
    }
}

private struct ResponseSection: View {
    let transaction: HTTPTransaction
    let onGenerateCodable: () -> Void

    var body: some View {
        if let response = transaction.response {
            BodySection(
                payload: response.body,
                headers: response.headers,
                onGenerateCodable: transaction.codableSource == nil ? nil : onGenerateCodable
            )
        } else if let error = transaction.errorDescription {
            ContentUnavailableView("Request Failed", systemImage: "exclamationmark.triangle", description: Text(error))
        } else {
            ProgressView("Waiting for response…")
        }
    }
}

private struct RequestSection: View {
    let request: HTTPTransaction.Request

    private var queryItems: [URLQueryItem] {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            if !queryItems.isEmpty {
                DisclosureGroup("Query Parameters (\(queryItems.count))") {
                    ScrollView {
                        Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 6) {
                            ForEach(Array(queryItems.enumerated()), id: \.offset) { _, item in
                                GridRow {
                                    Text(item.name)
                                        .foregroundStyle(.secondary)
                                    Text(item.value ?? "")
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .font(.footnote.monospaced())
                        .padding(.top, 8)
                    }
                    .frame(maxHeight: 200)
                }
                .padding()
                .netLensCard()
                .padding(.horizontal)
                .padding(.bottom, 12)
            }

            BodySection(payload: request.body, headers: request.headers)
        }
    }
}

private struct BodySection: View {
    let payload: HTTPTransaction.Body
    let headers: [String: String]
    var onGenerateCodable: (() -> Void)?

    private var contentType: String? {
        headers.header(named: "Content-Type")
    }

    var body: some View {
        if payload.isTruncated {
            ContentUnavailableView(
                "Body Not Stored",
                systemImage: "scissors",
                description: Text("The body is \(payload.byteCount.formatted(.byteCount(style: .file, spellsOutZero: false))), above maxPayloadBytes.")
            )
        } else if let data = payload.data, !data.isEmpty {
            if contentType?.lowercased().hasPrefix("image/") == true, let image = UIImage(data: data) {
                ScrollView {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: image.size.width)
                        .padding()
                }
            } else {
                BodyViewer(data: data, contentType: contentType, onGenerateCodable: onGenerateCodable)
                    .background(NetLensTheme.codeSurface, in: .rect(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(NetLensTheme.border)
                    }
                    .padding(.horizontal)
            }
        } else {
            ContentUnavailableView("No Body", systemImage: "doc")
        }
    }
}

private struct HeadersSection: View {
    let transaction: HTTPTransaction
    let sensitiveHeaders: Set<String>

    @State private var revealed: Set<String> = []

    var body: some View {
        List {
            section("Request", key: "request", headers: transaction.request.headers)
            if let response = transaction.response {
                section("Response", key: "response", headers: response.headers)
            }
        }
        .listStyle(.insetGrouped)
        .netLensBackground()
    }

    private func section(_ title: String, key: String, headers: [String: String]) -> some View {
        Section(title) {
            if headers.isEmpty {
                Text("No headers")
                    .foregroundStyle(.secondary)
            }
            ForEach(headers.sortedByName, id: \.key) { name, value in
                let id = "\(key).\(name)"
                let isSensitive = HeaderRedaction.isSensitive(name, in: sensitiveHeaders)
                let isMasked = isSensitive && !revealed.contains(id)
                let shown = isMasked ? HeaderRedaction.mask : value

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(shown)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                    Spacer()
                    if isSensitive {
                        Button(isMasked ? "Reveal" : "Hide", systemImage: isMasked ? "eye" : "eye.slash") {
                            if isMasked {
                                revealed.insert(id)
                            } else {
                                revealed.remove(id)
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = "\(name): \(shown)"
                    }
                }
            }
        }
        .listRowBackground(NetLensTheme.surface)
    }
}
