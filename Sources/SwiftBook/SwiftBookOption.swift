import SwiftUI

/// Something SwiftBook reads from a story, which Xcode's canvas ignores. Attach options with
/// ``SwiftUICore/View/swiftBook(_:)``.
public struct SwiftBookOption: Sendable {
    var readiness = Readiness()
    var inputs: Set<String> = []

    /// Waits to capture the story until `isReady` is true.
    ///
    /// Use it for a view that loads asynchronously and knows when it has finished drawing, such
    /// as a web view whose page reports that it has painted:
    ///
    /// ```swift
    /// #Preview("Popup") {
    ///     @Previewable @State var drawn = false
    ///     PopupHost(onDrawn: { drawn = true })
    ///         .swiftBook(.ready(drawn))
    /// }
    /// ```
    ///
    /// SwiftBook waits until every flag in the story is true, then for the render to hold still.
    /// A flag still false after 30 seconds fails the render, naming where it was attached: the
    /// line of this call, or of the `#Preview` around it.
    ///
    /// Attach it to a view that is present from the story's first frame: SwiftBook can't wait on
    /// a flag it hasn't seen.
    public static func ready(
        _ isReady: Bool, fileID: String = #fileID, line: Int = #line
    ) -> SwiftBookOption {
        SwiftBookOption(
            readiness: Readiness(waiting: isReady ? [] : ["\(fileID):\(line)"], flags: 1))
    }

    /// Tells `swiftbook test --changed` that the story reads the files at `urls`, so that a
    /// change to one renders the story again.
    ///
    /// `--changed` follows the Swift code a story runs, but not the other files it loads. Name
    /// them here, with the same URLs the view loads, such as a web view's page from the source
    /// tree:
    ///
    /// ```swift
    /// let popup = URL(filePath: #filePath).deletingLastPathComponent()
    ///     .appending(path: "../../SafariExtension")
    ///
    /// #Preview("Popup") {
    ///     PopupHost(page: popup.appending(path: "popup.html"))
    ///         .swiftBook(.reads(popup.appending(path: "popup.html"),
    ///                           popup.appending(path: "popup.js")))
    /// }
    /// ```
    ///
    /// A URL may name a directory, which counts everything in it. Attach the option inside the
    /// view that loads the files, and every story that shows that view reads them. SwiftBook
    /// learns them when it renders the story, so a story renders once before a change to them
    /// can render it again. Xcode's canvas ignores them.
    public static func reads(_ urls: URL...) -> SwiftBookOption {
        SwiftBookOption(inputs: Set(urls.map { $0.standardizedFileURL.path }))
    }
}

extension View {
    /// Attaches SwiftBook metadata to this view. It doesn't change how the view looks, in
    /// SwiftBook or in Xcode.
    public func swiftBook(_ options: SwiftBookOption...) -> some View {
        let readiness = options.reduce(into: Readiness()) { $0.merge($1.readiness) }
        let inputs = options.reduce(into: Set<String>()) { $0.formUnion($1.inputs) }
        return transformPreference(ReadinessKey.self) { $0.merge(readiness) }
            .transformPreference(InputsKey.self) { $0.formUnion(inputs) }
    }
}

/// Carries the files a story's views read, as absolute paths, from them to SwiftBook's
/// renderers.
package enum InputsKey: PreferenceKey {
    package static let defaultValue: Set<String> = []

    package static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) {
        value.formUnion(nextValue())
    }
}

/// The readiness flags in a view and its descendants.
package struct Readiness: Equatable, Sendable {
    /// Where each flag that is false was attached, as `Module/File.swift:42`.
    package var waiting: [String] = []
    /// How many flags there are.
    package var flags = 0

    package init(waiting: [String] = [], flags: Int = 0) {
        self.waiting = waiting
        self.flags = flags
    }

    /// Whether every flag is true.
    package var isReady: Bool { waiting.isEmpty }

    mutating func merge(_ other: Readiness) {
        waiting += other.waiting
        flags += other.flags
    }
}

/// Carries ``Readiness`` from a story's views to SwiftBook's renderers.
package enum ReadinessKey: PreferenceKey {
    package static let defaultValue = Readiness()

    package static func reduce(value: inout Readiness, nextValue: () -> Readiness) {
        value.merge(nextValue())
    }
}
