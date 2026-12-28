//
//  TransactionListView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 23/12/26.
//

import SwiftUI

enum InspectorDestination: Hashable {
    case rules
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case har = "HAR"
    case postman = "Postman Collection"

    var id: Self { self }

    var symbolName: String {
        switch self {
        case .har: "doc.badge.arrow.up"
        case .postman: "tray.full"
        }
    }

    var fileExtension: String {
        switch self {
        case .har: "har"
        case .postman: "postman_collection.json"
        }
    }
}

struct TransactionListView: View {
    @Bindable var model: InspectorModel
    let onClose: () -> Void

    @State private var rawExport: ExportFormat?
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?

    var body: some View {
        let transactions = model.visibleTransactions

        List(transactions) { transaction in
            NavigationLink(value: transaction.id) {
                TransactionRow(transaction: transaction)
            }
            .listRowBackground(NetLensTheme.surface)
            .listRowSeparatorTint(NetLensTheme.separator)
        }
        .listStyle(.insetGrouped)
        .netLensBackground()
        .overlay {
            if transactions.isEmpty {
                emptyState
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ListHeader(model: model)
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: UUID.self) { id in
            TransactionDetailView(model: model, id: id)
        }
        .navigationDestination(for: InspectorDestination.self) { _ in
            MockRulesListView(model: model)
        }
        .confirmationDialog(
            "Export \(rawExport?.rawValue ?? "") with real header values?",
            isPresented: Binding(get: { rawExport != nil }, set: { if !$0 { rawExport = nil } }),
            titleVisibility: .visible,
            presenting: rawExport
        ) { format in
            Button("Export with Secrets", role: .destructive) {
                export(format, redacted: false)
            }
        } message: { _ in
            Text("Tokens, cookies and API keys will be written in plain text. Bodies are never redacted.")
        }
        .alert("Export Failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .shareSheet(for: $exportedFile)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", action: onClose)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("Export", systemImage: "square.and.arrow.up") {
                    ForEach(ExportFormat.allCases) { format in
                        Section {
                            Button("Export \(format.rawValue)", systemImage: format.symbolName) {
                                export(format, redacted: true)
                            }
                            Button("Export \(format.rawValue) with Secrets", systemImage: "key") {
                                rawExport = format
                            }
                        }
                    }
                }
                .disabled(transactions.isEmpty)
                NavigationLink(value: InspectorDestination.rules) {
                    Label("Rules", systemImage: model.rules.contains(where: \.isEnabled) ? "theatermasks.fill" : "theatermasks")
                }
                Button("Clear", systemImage: "trash", role: .destructive, action: model.clear)
                    .disabled(model.transactions.isEmpty)
            }
        }
    }

    /// Exports what the list currently shows, so filters and search narrow the file (ADR-021).
    private func export(_ format: ExportFormat, redacted: Bool) {
        do {
            let data = switch format {
            case .har:
                try HARExporter.document(
                    for: model.visibleTransactions,
                    sensitiveHeaders: model.sensitiveHeaders,
                    redactsSensitiveHeaders: redacted
                )
            case .postman:
                try PostmanExporter.document(
                    for: model.visibleTransactions,
                    sensitiveHeaders: model.sensitiveHeaders,
                    redactsSensitiveHeaders: redacted
                )
            }
            exportedFile = try ExportedFile.write(data, named: ExportedFile.timestampedName("NetLens", extension: format.fileExtension))
        } catch {
            exportError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.transactions.isEmpty {
            ContentUnavailableView(
                "No Requests Yet",
                systemImage: "network",
                description: Text("Requests made by the app will appear here.")
            )
        } else if !model.searchText.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else {
            ContentUnavailableView("No Matching Requests", systemImage: "line.3.horizontal.decrease.circle")
        }
    }
}

private struct ListHeader: View {
    @Bindable var model: InspectorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                NetLensMark()
                VStack(alignment: .leading, spacing: 2) {
                    Text("NetLens")
                        .font(.title.weight(.heavy))
                        .accessibilityAddTraits(.isHeader)
                    Text(model.summary)
                        .font(.subheadline)
                        .foregroundStyle(NetLensTheme.secondaryText)
                        .contentTransition(.numericText())
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(NetLensTheme.secondaryText)
                TextField("Search URL or GraphQL operation", text: $model.searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !model.searchText.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") {
                        model.searchText = ""
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(NetLensTheme.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .netLensCard()

            Picker("Filter", selection: $model.filter) {
                ForEach(TransactionFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { NetLensBackground() }
    }
}

struct TransactionRow: View {
    let transaction: HTTPTransaction

    private var title: String {
        transaction.graphQLOperation ?? transaction.displayPath
    }

    private var subtitle: String {
        let time = transaction.startDate.formatted(.dateTime.hour().minute().second())
        if transaction.graphQLOperation != nil {
            return "GraphQL · \(transaction.displayPath) · \(time)"
        }
        return [transaction.request.url?.host(), time].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(transaction.statusDot)
                .frame(width: 8, height: 8)
                .shadow(color: transaction.statusDot, radius: 3)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    MethodBadge(method: transaction.request.method)
                    Text(title)
                        .font(.subheadline.monospaced().weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 6) {
                    if let symbol = transaction.source.symbolName {
                        Image(systemName: symbol)
                            .foregroundStyle(transaction.source.tint)
                            .accessibilityLabel(transaction.source.summary)
                    }
                    if transaction.duplicate != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Duplicate request")
                    }
                    Text(subtitle)
                        .foregroundStyle(NetLensTheme.secondaryText)
                        .lineLimit(1)
                }
                .font(.caption.monospacedDigit())
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 5) {
                StatusPill(transaction: transaction)
                Text(transaction.durationText ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(NetLensTheme.secondaryText)
            }
        }
        .padding(.vertical, 2)
    }
}
