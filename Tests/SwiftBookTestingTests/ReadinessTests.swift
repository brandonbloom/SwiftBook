#if os(macOS)
    import Foundation
    import SwiftBookCore
    import SwiftBookTesting
    import Testing

    /// Stories that say when they're ready, rendered in process.
    @MainActor @Suite struct ReadinessTests {
        func story(_ name: String) async throws -> Story {
            try #require(
                await SwiftBook.stories().first {
                    $0.id == "SwiftBookTestingTests/Readiness/\(name)"
                }
            ).story
        }

        @Test func waitsForTheStoryToBeReady() async throws {
            let start = ContinuousClock.now
            let later = try await MacRenderer.render(try await story("Loads later"))
            #expect(ContinuousClock.now - start >= .milliseconds(300))
            // Captured loaded, not as it first held still.
            let loaded = try await MacRenderer.render(try await story("Loaded"))
            let pixels = [later, loaded].map { $0.image.dataProvider?.data as Data? }
            #expect(pixels[0] != nil && pixels[0] == pixels[1])
        }

        @Test func reportsTheFilesAStoryReads() async throws {
            let here = URL(filePath: #filePath).deletingLastPathComponent()
            let snapshot = try await MacRenderer.render(try await story("Reads files"))
            // Each once, standardized, however many views name it.
            #expect(
                snapshot.inputs
                    == ["Card.swift", "ReadinessTests.swift"].map {
                        here.appending(path: $0).standardizedFileURL.path
                    })
            #expect(try await MacRenderer.render(try await story("Loaded")).inputs == [])
        }

                @Test func failsAStoryThatNeverBecomesReady() async throws {
            let error = try #require(
                await #expect(throws: RenderError.self) {
                    try await MacRenderer.render(
                        try await story("Never ready"), timeout: .milliseconds(500),
                        readinessTimeout: .milliseconds(500))
                })
            // Names only the flag still false. Inside a #Preview, where it was attached is the
            // #Preview, which macro expansion gives as the location.
            #expect(
                error.description
                    == "Couldn't render SwiftBookTestingTests/Readiness/Never ready: never became ready within 0.5 seconds: waiting on SwiftBookTestingTests/Readiness.swift:28"
            )
        }
    }
#endif
