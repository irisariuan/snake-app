import SnakeMobile
import SwiftUI

/// The scripts that rules can ask (SnakeKit ExtensionViews.swift).
struct ExtensionsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ExtensionDraft?

    var body: some View {
        ExtensionsForm(host: model, editing: $editing)
            .navigationTitle("Extensions")
            .navigationBarTitleDisplayMode(.inline)
    }
}
