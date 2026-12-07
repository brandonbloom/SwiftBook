import SwiftBook
import SwiftUI

// Stories for ReadinessTests: one that loads, one already loaded, one that never loads, and one
// that names files it reads.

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

#Preview("Reads files", traits: .sizeThatFitsLayout) {
    let here = URL(filePath: #filePath).deletingLastPathComponent()
    VStack {
        Status(text: "Card").swiftBook(.reads(here.appending(path: "Card.swift")))
        Status(text: "Both")
            .swiftBook(
                .ready(true), .reads(here.appending(path: "../SwiftBookTestingTests/Card.swift")),
                .reads(here.appending(path: "ReadinessTests.swift")))
    }
}
