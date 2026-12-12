import SwiftUI

/// Stands in for an area until it is migrated into the main window.
struct AreaPlaceholderView: View {
    let area: AppArea

    var body: some View {
        ContentUnavailableView(
            area.title,
            systemImage: area.symbolName,
            description: Text("This area will follow in a later version."))
    }
}

#Preview {
    AreaPlaceholderView(area: .clipboard)
}
