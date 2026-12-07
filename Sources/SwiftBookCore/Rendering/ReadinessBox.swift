import SwiftBook
import SwiftUI

/// The latest ``Readiness`` a rendering story reported, for the capture loop to read, and the
/// files it said it reads.
@MainActor final class ReadinessBox {
    var value = Readiness()
    /// The files the story reads, as absolute paths, from `.swiftBook(.reads(_:))`.
    var inputs: Set<String> = []

    /// `view`, reporting its readiness and inputs here.
    func reporting(_ view: some View) -> AnyView {
        AnyView(
            view.onPreferenceChange(ReadinessKey.self) { value in self.value = value }
                .onPreferenceChange(InputsKey.self) { inputs in self.inputs = inputs })
    }

    /// Why the story isn't ready, for an error.
    func problem(after timeout: Duration) -> String {
        "never became ready within \(timeout): waiting on "
            + value.waiting.joined(separator: ", ")
    }
}
