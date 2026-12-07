#if os(macOS)
    import Foundation
    import SwiftBookCore
    import Testing

    @testable import SwiftBookCLI

    @Suite struct ChangedSnapshotsTests {
        typealias Outcome = ChangedSnapshots.Outcome

        func reason(
            impact: String? = nil, past: Outcome? = Outcome(passed: true, reference: "a"),
            reference: String? = "a", changedInputs: [String] = [], settingsChanged: Bool = false
        ) -> String? {
            ChangedSnapshots.reason(
                impact: impact, past: past, reference: reference, changedInputs: changedInputs,
                settingsChanged: settingsChanged)
        }

        @Test func skipsWhenItsLastResultHolds() {
            #expect(reason() == nil)
        }

        @Test func rendersWhenAnythingItsResultDependsOnChanged() {
            #expect(reason(impact: "M/A.swift changed") == "M/A.swift changed")
            #expect(reason(past: nil) == "it has no past result")
            #expect(reason(past: Outcome(passed: false, reference: "a")) == "it failed last time")
            #expect(reason(reference: "b") == "its reference changed")
            #expect(reason(reference: nil) == "its reference changed")
            #expect(reason(settingsChanged: true) == "the run's settings changed")
            #expect(reason(changedInputs: ["App/popup.js"]) == "App/popup.js changed")
            #expect(
                reason(changedInputs: ["App/popup.css", "App/popup.js"])
                    == "App/popup.css, App/popup.js changed")
        }

        @Test func findsTheFilesAStoryReadsThatChanged() {
            let past = Outcome(
                passed: true, reference: "a", inputs: ["b.js": "1", "a.css": "2", "c.html": "3"])
            let now = ["a.css": "2", "b.js": "changed", "c.html": "missing"]
            #expect(
                ChangedSnapshots.changedInputs(past) { now[$0]! } == ["b.js", "c.html"])
            #expect(ChangedSnapshots.changedInputs(Outcome(passed: true)) { _ in "x" } == [])
            #expect(ChangedSnapshots.changedInputs(nil) { _ in "x" } == [])
        }

        @Test func hashesFilesAndDirectories() throws {
            let directory = FileManager.default.temporaryDirectory.appending(
                path: "ChangedSnapshotsTests-\(UUID())", directoryHint: .isDirectory)
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: directory.appending(path: "sub"), withIntermediateDirectories: true)
            let file = directory.appending(path: "popup.js")
            try Data("one".utf8).write(to: file)
            try Data("two".utf8).write(to: directory.appending(path: "sub/popup.css"))
            let hash = ChangedSnapshots.inputHash
            #expect(hash(file) == ChangedSnapshots.referenceHash(file))
            #expect(hash(directory.appending(path: "gone.js")) == "missing")

            let before = hash(directory)
            try Data("ignored".utf8).write(to: directory.appending(path: ".DS_Store"))
            #expect(hash(directory) == before)
            try Data("three".utf8).write(to: directory.appending(path: "sub/popup.css"))
            let edited = hash(directory)
            #expect(edited != before)
            try fileManager.moveItem(
                at: directory.appending(path: "sub/popup.css"),
                to: directory.appending(path: "popup.css"))
            #expect(hash(directory) != edited)
        }

        @Test func recordsFilesInTheRepositoryByTheirPathInIt() throws {
            let project = try project()
            let changed = ChangedSnapshots(project: project, device: .mac)
            let outside = "/Library/Fonts/Some.ttf"
            // Not in a repository yet.
            let file = project.root.appending(path: "App/popup.js").path
            #expect(changed.inputKey(file).hasSuffix("/App/popup.js"))
            #expect(changed.inputKey(outside) == outside)

            #expect(Shell.run(["git", "init", "-q"], in: project.root)?.succeeded == true)
            let repository = ChangedSnapshots(
                project: try Project(containing: project.root), device: .mac)
            #expect(repository.inputKey(file) == "App/popup.js")
            #expect(
                repository.inputKey(project.root.appending(path: "Sources/../App/popup.js").path)
                    == "App/popup.js")
            #expect(repository.inputKey(outside) == outside)
            #expect(
                repository.inputURL("App/popup.js").resolvingSymlinksInPath().path
                    == URL(filePath: file).resolvingSymlinksInPath().path)
            #expect(repository.inputURL(outside).path == outside)
        }

        @Test func readsPastResultsSavedBeforeInputs() throws {
            let json = #"{"settings":"s","outcomes":{"t":{"passed":true,"reference":"a"}}}"#
            let past = try JSONDecoder().decode(ChangedSnapshots.Past.self, from: Data(json.utf8))
            #expect(past.outcomes["t"] == Outcome(passed: true, reference: "a"))
        }

        /// A scratch package.
        func project() throws -> Project {
            let root = FileManager.default.temporaryDirectory.appending(
                path: "ChangedSnapshotsTests-\(UUID())", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("// swift-tools-version: 6.2\n".utf8).write(
                to: root.appending(path: "Package.swift"))
            return try Project(containing: root)
        }

        @Test func namesEachSnapshotByDeviceAndAppearance() throws {
            let project = try project()
            let story = StoryID(module: "M", group: "G", name: "S")
            let mac = ChangedSnapshots(project: project, device: .mac)
            let iphone = ChangedSnapshots(project: project, device: .iphone)
            let tests = [
                mac.recording(story, .light), mac.recording(story, .dark),
                iphone.recording(story, .light),
            ]
            #expect(Set(tests.map(\.test)).count == 3)
            #expect(tests.map(\.scope) == ["mac", "mac", "iphone"])
        }

        @Test func remembersPastResults() throws {
            let changed = ChangedSnapshots(project: try project(), device: .mac)
            #expect(changed.past() == nil)
            try FileManager.default.createDirectory(
                at: changed.buildDirectory, withIntermediateDirectories: true)
            let past = ChangedSnapshots.Past(
                settings: "s", outcomes: ["mac/light/M/G/S": Outcome(passed: true, reference: nil)])
            try changed.save(past)
            #expect(changed.past()?.outcomes == past.outcomes)
            #expect(changed.past()?.settings == "s")
        }
    }
#endif
