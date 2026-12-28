//
//  ShareSheet.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 28/12/26.
//

import SwiftUI
import UIKit

struct ExportedFile: Identifiable {
    let url: URL

    var id: URL { url }

    static func write(_ data: Data, named name: String) throws -> ExportedFile {
        let directory = FileManager.default.temporaryDirectory.appending(path: "NetLens", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try data.write(to: url, options: .atomic)
        return ExportedFile(url: url)
    }

    static func timestampedName(_ prefix: String, extension pathExtension: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(prefix)-\(formatter.string(from: Date())).\(pathExtension)"
    }
}

/// `ShareLink` cannot be triggered after a confirmation dialog, so exports present the activity sheet directly.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension View {
    func shareSheet(for file: Binding<ExportedFile?>) -> some View {
        sheet(item: file) { file in
            ShareSheet(items: [file.url])
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }
}
