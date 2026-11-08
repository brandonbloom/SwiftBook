import SwiftBook
import SwiftUI

// Stories for ReadinessTests: one that loads, one already loaded, and one that never loads.

private struct Status: View {
    let text: String

    var body: some View {
        Text(text).padding().frame(width: 160)
    }
}

#Preview("Loads later", traits: .sizeThatFitsLayout) {
    @Previewable @State var loaded = false
    Status(text: loaded ? "Loaded" : "Loading")
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            loaded = true
        }
        .swiftBook(.ready(loaded))
}

#Preview("Loaded", traits: .sizeThatFitsLayout) {
    Status(text: "Loaded")
}

#Preview("Never ready", traits: .sizeThatFitsLayout) {
    VStack {
        Status(text: "Ready").swiftBook(.ready(true))
        Status(text: "Loading").swiftBook(.ready(false))
    }
}
