#if os(macOS)
    import CryptoKit
    import Foundation
    import ImpactAnalysis
    import MachO
    import SwiftBookCore

    /// Experimental: which snapshots `swiftbook test --changed` renders on a device, and what it
    /// remembers of each run.
    ///
    /// The renderer is built instrumented, into a build directory of its own, and records the code
    /// each snapshot's render runs. SwiftImpact compares that with the next build, and says which
    /// snapshots a change may have impacted. SwiftBook adds what only it knows: a snapshot renders
    /// again if it failed last time, if its reference changed, if a file its story said it reads
    /// changed, or if the run's settings did.
    struct ChangedSnapshots {
        let project: Project
        let device: Device

        /// The instrumented build, shared by every device. Its past results go with it.
        var buildDirectory: URL {
            project.root.appending(path: ".build/swiftbook/changed", directoryHint: .isDirectory)
        }

        /// The renderer's host, building into ``buildDirectory`` with SwiftImpact's arguments.
        var host: RendererHost {
            RendererHost(
                package: project.root, scratchPath: buildDirectory,
                buildArguments: ImpactAnalysis.buildArguments)
        }

        /// What to launch renderers with, so they record into ``buildDirectory``.
        var environment: [String: String] { ImpactAnalysis.environment(for: buildDirectory) }

        /// What the render of `story` in `appearance` records.
        func recording(_ story: StoryID, _ appearance: RenderEnvironment.Appearance)
            -> RenderRecording
        {
            RenderRecording(
                test: "\(device.rawValue)/\(appearance.rawValue)/\(story)", scope: device.rawValue)
        }

        /// What a past run found for one snapshot.
        struct Outcome: Codable, Equatable {
            var passed: Bool
            /// A hash of the snapshot's reference after the run, `nil` if it had none.
            var reference: String?
            /// The reference's path, so a run can check it without asking a renderer for the
            /// stories. Missing from results saved before it was recorded.
            var path: String?
            /// A hash of each file the story said it reads, by ``inputKey(_:)``. `nil` in results
            /// saved before SwiftBook recorded them, and when it reads none.
            var inputs: [String: String]? = nil
        }

        /// The device's past results, and the settings they hold for.
        struct Past: Codable {
            var settings: String
            var outcomes: [String: Outcome]
            /// The OS the renderer reported, which ``settings`` includes.
            var osVersion: String?
            /// What the renderer ran on: ``ChangedSnapshots/runtime(for:)``.
            var runtime: String?
            /// The renderer's build: ``ChangedSnapshots/buildIdentity(of:)``.
            var build: String?
        }

        var pastURL: URL { buildDirectory.appending(path: "swiftbook-\(device.rawValue).json") }

        func past() -> Past? {
            (try? Data(contentsOf: pastURL)).flatMap {
                try? JSONDecoder().decode(Past.self, from: $0)
            }
        }

        func save(_ past: Past) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try encoder.encode(past).write(to: pastURL, options: .atomic)
        }

        /// Besides the code and references, results depend on this CLI, the renderer's OS,
        /// the comparison tolerance, and, on Mac only, the capture method.
        static func settings(
            for device: Device, osVersion: String?, tolerance: ImageDiff.Tolerance,
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> String {
            var settings = "swiftbook \(codeIdentity); os \(osVersion ?? "unknown")"
            if device == .mac {
                let capture = (try? CaptureMethod.current(environment))?.rawValue ?? "unknown"
                settings += "; capture \(capture)"
            }
            return "\(settings); \(tolerance)"
        }

        /// A hash of this `swiftbook`'s machine code and constants. Unlike its modification
        /// time, it holds when the same code is linked again, as it is in every new checkout
        /// or worktree, and after SwiftPM relinks it for no change of its own.
        static let codeIdentity: String = {
            let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
            var hash = SHA256()
            var found = false
            for section in ["__text", "__const"] {
                var size: UInt = 0
                guard let data = getsectiondata(header, "__TEXT", section, &size) else { continue }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: data, count: Int(size)))
                found = true
            }
            return found ? hex(hash.finalize()) : "unknown"
        }()

        /// What a change of settings from `old` to `new` was, for a person to read, such as
        /// `os 27.0.0 → 27.2.0`.
        static func change(from old: String, to new: String) -> String {
            func parts(_ settings: String) -> [(key: String, value: String)] {
                settings.components(separatedBy: "; ").map { part in
                    let key = part.prefix { $0 != " " && $0 != "(" }
                    return (
                        String(key), part.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                    )
                }
            }
            let before = Dictionary(parts(old), uniquingKeysWith: { first, _ in first })
            let changes = parts(new).compactMap { part -> String? in
                let previous = before[part.key]
                guard previous != part.value else { return nil }
                switch part.key {
                case "swiftbook": return "swiftbook's code changed"
                case "Tolerance": return "the tolerance changed"
                default: return "\(part.key) \(previous ?? "none") → \(part.value)"
                }
            }
            return changes.isEmpty ? "the run's settings changed" : changes.joined(separator: ", ")
        }

        /// What a device's renderer runs on, besides its OS version: the simulator runtime's
        /// identifier and build, or the Mac's OS.
        static func runtime(for device: Device) -> String? {
            guard device != .mac else {
                return ProcessInfo.processInfo.operatingSystemVersionString
            }
            return (try? Simulator.runtime(for: device)).map { "\($0.identifier) \($0.build)" }
        }

        /// The UUID of the Mach-O executable at `url`, which the linker derives from its
        /// contents, or `nil` if it can't be read.
        static func buildIdentity(of url: URL) -> String? {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 1 << 16), data.count >= 32 else {
                return nil
            }
            let bytes = [UInt8](data)
            func word(_ offset: Int) -> UInt32? {
                guard offset >= 0, offset + 4 <= bytes.count else { return nil }
                return bytes[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }
            }
            // MH_MAGIC_64, little-endian.
            guard word(0) == 0xfeed_facf, let count = word(16) else { return nil }
            var offset = 32
            for _ in 0..<count {
                guard let command = word(offset), let size = word(offset + 4), size >= 8 else {
                    return nil
                }
                if command == UInt32(LC_UUID), offset + 24 <= bytes.count {
                    return bytes[offset + 8..<offset + 24].map { String(format: "%02x", $0) }
                        .joined()
                }
                offset += Int(size)
            }
            return nil
        }

        /// Whether `past` shows that no snapshot can need to render, without a renderer to list
        /// the stories: it's from the same `build` of the renderer, on the same `runtime`, with
        /// the same settings, every snapshot passed, and no reference, or file a story said it
        /// reads, changed since. `inputHash` hashes a file by its ``inputKey(_:)``.
        static func nothingToRender(
            for device: Device, past: Past?, build: String?, runtime: String?,
            tolerance: ImageDiff.Tolerance,
            inputHash: (String) -> String
        ) -> Bool {
            guard let past, let build, past.build == build, past.runtime == runtime,
                !past.outcomes.isEmpty,
                past.settings
                    == settings(for: device, osVersion: past.osVersion, tolerance: tolerance)
            else { return false }
            return past.outcomes.values.allSatisfy { outcome in
                guard outcome.passed, let path = outcome.path else { return false }
                return referenceHash(URL(filePath: path)) == outcome.reference
                    && changedInputs(outcome, hash: inputHash).isEmpty
            }
        }

        /// A hash of the reference at `url`, `nil` if there's none.
        static func referenceHash(_ url: URL) -> String? {
            (try? Data(contentsOf: url)).map { hex(SHA256.hash(data: $0)) }
        }

        private static func hex(_ digest: SHA256.Digest) -> String {
            digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        }

        /// What a file a story reads is recorded as: its path in the repository, or, outside one,
        /// its absolute path. Results then survive moving the checkout.
        func inputKey(_ path: String) -> String {
            let path = Self.canonical(URL(filePath: path))
            guard let root = project.repository?.root else { return path }
            let prefix = Self.canonical(root) + "/"
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
        }

        /// `url`'s absolute path with `..` and symbolic links resolved, as far as it exists, so
        /// that `/var/x` and `/private/var/x` agree whether or not `x` does.
        static func canonical(_ url: URL) -> String {
            var existing = url.standardizedFileURL
            var rest: [String] = []
            while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
                rest.insert(existing.lastPathComponent, at: 0)
                existing.deleteLastPathComponent()
            }
            var resolved = existing.path
            if let real = realpath(existing.path, nil) {
                resolved = String(cString: real)
                free(real)
            }
            guard !rest.isEmpty else { return resolved }
            if resolved.hasSuffix("/") { resolved.removeLast() }
            return ([resolved] + rest).joined(separator: "/")
        }

        /// Where the file recorded as `key` is.
        func inputURL(_ key: String) -> URL {
            if key.hasPrefix("/") { return URL(filePath: key) }
            return (project.repository?.root ?? project.root).appending(path: key)
        }

        /// A hash of the file at `url`; for a directory, of the names and contents of every file
        /// in it but hidden ones; and `"missing"` if there's nothing there.
        static func inputHash(_ url: URL) -> String {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            else { return "missing" }
            guard isDirectory.boolValue else { return referenceHash(url) ?? "unreadable" }
            var hasher = SHA256()
            for name in (FileManager.default.subpaths(atPath: url.path) ?? []).sorted() {
                let file = url.appending(path: name)
                var isDirectory: ObjCBool = false
                // Hidden files, such as .DS_Store, come and go on their own.
                guard
                    !name.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                    FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                hasher.update(data: Data("\(name)\0\(referenceHash(file) ?? "unreadable")\0".utf8))
            }
            return hex(hasher.finalize())
        }

        /// The files of `past` whose hash isn't the one `hash` gives now, sorted.
        static func changedInputs(_ past: Outcome?, hash: (String) -> String) -> [String] {
            (past?.inputs ?? [:]).filter { hash($0.key) != $0.value }.map(\.key).sorted()
        }

        /// Why a snapshot needs to render, or `nil` if its last result still holds.
        ///
        /// `impact` is SwiftImpact's explanation if a change may have impacted it, `nil` if not.
        /// `changedInputs` are the files its story said it reads that changed since.
        /// `settingsChange` says how the run's settings changed since the past results, `nil` if
        /// they didn't.
        static func reason(
            impact: String?, past: Outcome?, reference: String?, changedInputs: [String] = [],
            settingsChange: String?
        ) -> String? {
            if let settingsChange { return "the run's settings changed: \(settingsChange)" }
            guard let past else { return "it has no past result" }
            if !past.passed { return "it failed last time" }
            if past.reference != reference { return "its reference changed" }
            if !changedInputs.isEmpty {
                return changedInputs.joined(separator: ", ") + " changed"
            }
            return impact
        }
    }
#endif
