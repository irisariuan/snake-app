import SnakeKit
import SwiftUI

/// The scripts that rules can ask (SnakeKit ExtensionViews.swift).
struct ExtensionsPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ExtensionDraft?

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else {
                ExtensionsForm(host: model, editing: $editing)
            }
        }
        .navigationTitle(model.title(.extensions))
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            guard case .extension(let draft)? = model.reopen?.draft else { return }
            editing = draft
            model.reopen = nil
        }
    }
}
