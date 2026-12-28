//
//  InspectorRootView.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import SwiftUI

struct InspectorRootView: View {
    let model: InspectorModel
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            TransactionListView(model: model, onClose: onClose)
        }
        .netLensStyle()
    }
}
