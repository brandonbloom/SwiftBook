import SwiftBook
import SwiftUI

/// The latest ``Readiness`` a rendering story reported, for the capture loop to read.
@MainActor final class ReadinessBox {
    var value = Readiness()

    /// `view`, reporting its readiness here.
    func reporting(_ view: some View) -> AnyView {
        AnyView(view.onPreferenceChange(ReadinessKey.self) { value in self.value = value })
    }

    /// Why the story isn't ready, for an error.
    func problem(after timeout: Duration) -> String {
        "never became ready within \(timeout): waiting on "
            + value.waiting.joined(separator: ", ")
    }
}
