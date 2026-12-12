#if os(macOS)
    import Foundation
    import SwiftBookCore
    import Testing

    @testable import SwiftBookCLI

    @Suite struct ChangedSnapshotsTests {
        typealias Outcome = ChangedSnapshots.Outcome

        func reason(
            impact: String? = nil, past: Outcome? = Outcome(passed: true, reference: "a"),
            reference: String? = "a", changedInputs: [String] = [], settingsChange: String? = nil
        ) -> String? {
            ChangedSnapshots.reason(
                impact: impact, past: past, reference: reference, changedInputs: changedInputs,
                settingsChange: settingsChange)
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
            #expect(
                reason(settingsChange: "os 27.0.0 → 27.2.0")
                    == "the run's settings changed: os 27.0.0 → 27.2.0")
            #expect(reason(changedInputs: ["App/popup.js"]) == "App/popup.js changed")
            #expect(
                reason(changedInputs: ["App/popup.css", "App/popup.js"])
                    == "App/popup.css, App/popup.js changed")
        }

        @Test(arguments: Device.allCases)
        func onlyMacDependsOnCaptureMethod(_ device: Device) {
            func settings(_ method: CaptureMethod) -> String {
                ChangedSnapshots.settings(
                    for: device, osVersion: "27.2.0", tolerance: .init(),
                    environment: [CaptureMethod.environmentVariable: method.rawValue])
            }
            let windowServer = settings(.windowServer)
            let emulated = settings(.emulated)
            if device == .mac {
                #expect(
                    ChangedSnapshots.change(from: windowServer, to: emulated)
                        == "capture windowServer → emulated")
            } else {
                #expect(windowServer == emulated)
            }
        }

        @Test func saysWhichSettingChanged() {
            let tolerance = ImageDiff.Tolerance()
            let old = ChangedSnapshots.settings(
                for: .iphone, osVersion: "27.0.0", tolerance: tolerance)
            #expect(
                ChangedSnapshots.change(
                    from: old,
                    to: ChangedSnapshots.settings(
                        for: .iphone, osVersion: "27.2.0", tolerance: tolerance))
                    == "os 27.0.0 → 27.2.0")
            var looser = tolerance
            looser.deltaE += 1
            #expect(
                ChangedSnapshots.change(
                    from: old,
                    to: ChangedSnapshots.settings(
                        for: .iphone, osVersion: "27.0.0", tolerance: looser))
                    == "the tolerance changed")
            #expect(
                ChangedSnapshots.change(
                    from: old.replacing(/^swiftbook [^;]+/, with: "swiftbook 1796500354.46"),
                    to: old) == "swiftbook's code changed")
        }

        /// The settings no longer change when the same `swiftbook` is linked again, which only
        /// its modification time did.
        @Test func identifiesSwiftBookByItsCode() {
            #expect(ChangedSnapshots.codeIdentity != "unknown")
            #expect(
                ChangedSnapshots.settings(for: .iphone, osVersion: "27.2.0", tolerance: .init())
                    .hasPrefix("swiftbook \(ChangedSnapshots.codeIdentity); os 27.2.0;"))
        }

        @Test func readsAnExecutablesUUID() throws {
            // A minimal 64-bit Mach-O header with a segment command, then LC_UUID.
            func word(_ value: UInt32) -> [UInt8] {
                withUnsafeBytes(of: value.littleEndian, Array.init)
            }
            let uuid: [UInt8] = Array(0..<16)
            var bytes = word(0xfeed_facf) + word(0x0100_000c) + word(0) + word(2) + word(2)
            bytes += word(16 + 24) + word(0) + word(0)
            bytes += word(0x19) + word(16) + [UInt8](repeating: 0, count: 8)
            bytes += word(0x1b) + word(24) + uuid
            let url = FileManager.default.temporaryDirectory.appending(path: "uuid-\(UUID())")
            try Data(bytes).write(to: url)
            #expect(
                ChangedSnapshots.buildIdentity(of: url) == "000102030405060708090a0b0c0d0e0f")
            try Data("not Mach-O, but long enough to be read as a header.".utf8).write(to: url)
            #expect(ChangedSnapshots.buildIdentity(of: url) == nil)
            #expect(ChangedSnapshots.buildIdentity(of: url.appending(path: "missing")) == nil)
        }

        @Test func skipsTheRendererOnlyWhenNothingCanRender() throws {
            let tolerance = ImageDiff.Tolerance()
            let reference = FileManager.default.temporaryDirectory.appending(
                path: "reference-\(UUID()).png")
            try Data("png".utf8).write(to: reference)
            let hash = ChangedSnapshots.referenceHash(reference)
            let past = ChangedSnapshots.Past(
                settings: ChangedSnapshots.settings(
                    for: .iphone, osVersion: "27.2.0", tolerance: tolerance),
                outcomes: [
                    "iphone/light/M/G/S": Outcome(
                        passed: true, reference: hash, path: reference.path)
                ],
                osVersion: "27.2.0", runtime: "iOS-27-2 24B8117", build: "b")
            func nothing(
                _ past: ChangedSnapshots.Past?, build: String? = "b",
                runtime: String? = "iOS-27-2 24B8117", tolerance: ImageDiff.Tolerance = .init(),
                inputs: [String: String] = ["App/popup.js": "1"]
            ) -> Bool {
                ChangedSnapshots.nothingToRender(
                    for: .iphone, past: past, build: build, runtime: runtime, tolerance: tolerance,
                    inputHash: { inputs[$0] ?? "missing" })
            }
            #expect(nothing(past))
            #expect(!nothing(nil))
            #expect(!nothing(past, build: "c"))
            #expect(!nothing(past, build: nil))
            #expect(!nothing(past, runtime: "iOS-27-2 24B9000"))
            var looser = tolerance
            looser.deltaE += 1
            #expect(!nothing(past, tolerance: looser))
            var failed = past
            failed.outcomes["iphone/light/M/G/S"]?.passed = false
            #expect(!nothing(failed))
            var unrecorded = past
            unrecorded.outcomes["iphone/light/M/G/S"]?.path = nil
            #expect(!nothing(unrecorded))
            var empty = past
            empty.outcomes = [:]
            #expect(!nothing(empty))
            var reads = past
            reads.outcomes["iphone/light/M/G/S"]?.inputs = ["App/popup.js": "1"]
            #expect(nothing(reads))
            #expect(!nothing(reads, inputs: ["App/popup.js": "2"]))
            #expect(!nothing(reads, inputs: [:]))
            try Data("new png".utf8).write(to: reference)
            #expect(!nothing(past))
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
            #expect(repository.inputKey(repository.inputURL("App/popup.js").path) == "App/popup.js")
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
