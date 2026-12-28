//
//  CodableGeneratorView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import SwiftUI
import UIKit

struct CodableGeneratorView: View {
    let data: Data

    @State private var rootName: String
    @State private var result: Result<String, any Error>?
    @Environment(\.dismiss) private var dismiss

    init(data: Data, suggestedName: String) {
        self.data = data
        _rootName = State(initialValue: suggestedName)
    }

    private var code: String? {
        try? result?.get()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LabeledContent("Root Type") {
                    TextField("Response", text: $rootName)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding()

                NetLensTheme.separator.frame(height: 1)

                switch result {
                case .success(let code):
                    BodyTextView(text: BodyRenderer.plain(code), findRequests: 0)
                case .failure(let error):
                    ContentUnavailableView("Cannot Generate", systemImage: "curlybraces", description: Text(error.localizedDescription))
                case nil:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background { NetLensBackground() }
            .navigationTitle("Codable")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let code {
                        ShareLink(item: code)
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = code
                        }
                    }
                }
            }
            .task(id: rootName) {
                do {
                    result = .success(try await CodableGenerator.render(data, rootName: rootName))
                } catch {
                    result = .failure(error)
                }
            }
        }
        .netLensStyle()
    }

}

extension HTTPTransaction {
    /// JSON bodies only; the generator validates the content itself.
    var codableSource: Data? {
        guard let data = response?.body.data, data.looksLikeJSON else { return nil }
        return data
    }

    var suggestedTypeName: String {
        let segment = request.url?.pathComponents.last { $0 != "/" && Int($0) == nil } ?? ""
        let name = Naming.typeName(segment)
        return name.isEmpty ? "Response" : "\(name)Response"
    }
}
