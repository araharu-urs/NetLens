//
//  MockRulesListView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 24/12/26.
//

import SwiftUI
import UniformTypeIdentifiers

struct MockRulesListView: View {
    let model: InspectorModel

    @State private var editing: MockRuleDraft?
    @State private var confirmsExport = false
    @State private var importsFile = false
    @State private var exportedFile: ExportedFile?
    @State private var message: (title: String, text: String)?

    var body: some View {
        List {
            ForEach(model.rules) { rule in
                HStack(spacing: 12) {
                    Button {
                        editing = MockRuleDraft(rule: rule)
                    } label: {
                        MockRuleRow(rule: rule)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)

                    Toggle("Enabled", isOn: Binding(
                        get: { rule.isEnabled },
                        set: { model.setRule(rule.id, enabled: $0) }
                    ))
                    .labelsHidden()
                }
                .listRowBackground(NetLensTheme.surface)
                .listRowSeparatorTint(NetLensTheme.separator)
            }
            .onDelete { offsets in
                model.deleteRules(ids: Set(offsets.map { model.rules[$0].id }))
            }
        }
        .netLensBackground()
        .overlay {
            if model.rules.isEmpty {
                ContentUnavailableView(
                    "No Rules",
                    systemImage: "theatermasks",
                    description: Text("Mock or pause a request from its detail screen, or create a rule from scratch.")
                )
            }
        }
        .navigationTitle("Rules")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Export Rules", systemImage: "square.and.arrow.up") {
                        confirmsExport = true
                    }
                    .disabled(model.rules.isEmpty)
                    Button("Import Rules", systemImage: "square.and.arrow.down") {
                        importsFile = true
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Rule", systemImage: "plus") {
                    Button("New Mock", systemImage: "theatermasks") {
                        editing = MockRuleDraft(kind: .mock)
                    }
                    Button("New Breakpoint", systemImage: "pause.circle") {
                        editing = MockRuleDraft(kind: .breakpoint)
                    }
                }
            }
        }
        .sheet(item: $editing) { draft in
            MockRuleEditorView(draft: draft, onSave: model.saveRule)
        }
        .confirmationDialog("Export \(model.rules.count) rules?", isPresented: $confirmsExport, titleVisibility: .visible) {
            Button("Export") {
                do {
                    exportedFile = try model.exportRules()
                } catch {
                    message = ("Export Failed", error.localizedDescription)
                }
            }
        } message: {
            Text("Mock bodies and headers are exported as they are and may contain tokens or personal data.")
        }
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [.json]) { result in
            Task {
                do {
                    let (added, updated) = try await model.importRules(from: result.get())
                    message = ("Rules Imported", "\(added) added, \(updated) updated.")
                } catch {
                    message = ("Import Failed", Self.describe(error))
                }
            }
        }
        .alert(message?.title ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message?.text ?? "")
        }
        .shareSheet(for: $exportedFile)
    }
}

extension MockRulesListView {
    static func describe(_ error: any Error) -> String {
        error is DecodingError ? "The file is not a NetLens rules file." : error.localizedDescription
    }
}

private struct MockRuleRow: View {
    let rule: MockRule

    private var summary: String {
        let method = rule.method?.rawValue ?? "ANY"
        return switch rule.kind {
        case .mock: "\(method) · \(rule.match.kind.rawValue) · \(rule.response.statusCode)"
        case .breakpoint(let phase): "\(method) · \(rule.match.kind.rawValue) · pause \(phase.rawValue)"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: rule.kind == .mock ? "theatermasks.fill" : "pause.circle.fill")
                .foregroundStyle(rule.kind == .mock ? NetLensTheme.coralText : NetLensTheme.accent)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(rule.match.displayPattern)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(NetLensTheme.secondaryText)
            }
        }
        .opacity(rule.isEnabled ? 1 : 0.5)
    }
}
