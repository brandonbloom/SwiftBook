import SwiftUI

/// Something SwiftBook reads from a story, which Xcode's canvas ignores. Attach options with
/// ``SwiftUICore/View/swiftBook(_:)``.
public struct SwiftBookOption: Sendable {
    let readiness: Readiness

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
}

extension View {
    /// Attaches SwiftBook metadata to this view. It doesn't change how the view looks, in
    /// SwiftBook or in Xcode.
    public func swiftBook(_ options: SwiftBookOption...) -> some View {
        let readiness = options.reduce(into: Readiness()) { $0.merge($1.readiness) }
        return transformPreference(ReadinessKey.self) { $0.merge(readiness) }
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
