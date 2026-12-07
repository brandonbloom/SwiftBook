#if os(macOS)
    import Foundation

    /// A simulated device, driven through `simctl`.
    package struct Simulator: Sendable {
        package let udid: String
        package let name: String

        package init(udid: String, name: String) {
            self.udid = udid
            self.name = name
        }

        /// The device type SwiftBook pins for each device class, so renders don't depend on
        /// which simulators someone happens to have.
        static func deviceType(for device: Device) throws -> (
            id: String, name: String, platform: String
        ) {
            switch device {
            case .iphone:
                ("com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro", "iPhone 17 Pro", "iOS")
            case .ipad:
                (
                    "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB",
                    "iPad Pro 11-inch", "iOS"
                )
            case .tv:
                (
                    "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K",
                    "Apple TV 4K", "tvOS"
                )
            case .mac, .catalyst:
                throw RendererError(description: "\(device) renders without a simulator")
            }
        }

        /// A simulator runtime, as `simctl list runtimes` describes it.
        package struct Runtime: Equatable, Sendable {
            package let identifier: String
            package let version: String
            package let build: String
        }

        /// The newest installed runtime of `device`'s platform, 27 or later: the one SwiftBook's
        /// simulators for `device` run.
        package static func runtime(for device: Device) throws -> Runtime {
            let type = try deviceType(for: device)
            let runtimes =
                try simctlJSON(["list", "runtimes", "--json"])["runtimes"] as? [[String: Any]] ?? []
            guard let runtime = newest(of: runtimes, platform: type.platform) else {
                throw RendererError(
                    description:
                        "No \(type.platform) 27 simulator runtime is installed. Install one in Xcode › Settings › Components."
                )
            }
            return runtime
        }

        /// The newest available runtime for `platform`, 27 or later, of `runtimes` as
        /// `simctl list runtimes --json` lists them. Of two with the same version, the one with
        /// the shorter identifier: the general runtime, not one for a single new device, such as
        /// `iOS-27-2-iPhone19-4`.
        static func newest(of runtimes: [[String: Any]], platform: String) -> Runtime? {
            runtimes.compactMap { entry -> Runtime? in
                guard (entry["platform"] as? String) == platform,
                    (entry["isAvailable"] as? Bool) == true,
                    let identifier = entry["identifier"] as? String,
                    let version = entry["version"] as? String,
                    (Int(version.prefix { $0 != "." }) ?? 0) >= 27
                else { return nil }
                return Runtime(
                    identifier: identifier, version: version,
                    build: entry["buildversion"] as? String ?? "")
            }.max {
                switch $0.version.compare($1.version, options: .numeric) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: $0.identifier.count > $1.identifier.count
                }
            }
        }

        /// SwiftBook's own simulator for `device` on the newest installed runtime of its platform
        /// (27 or later), created if it doesn't exist yet and booted. `number` picks one from
        /// ``SimulatorPool``: the first is named for its device, and the others add `#2`, `#3`,
        /// and so on.
        package static func dedicated(for device: Device, number: Int = 1, boot: Bool = true)
            throws -> Simulator
        {
            let type = try deviceType(for: device)
            let runtime = try runtime(for: device)
            let runtimeID = runtime.identifier
            let version = runtime.version
            let name =
                "SwiftBook \(type.name)\(number > 1 ? " #\(number)" : "") (\(type.platform) \(version))"
            let devices =
                try simctlJSON(["list", "devices", "--json"])["devices"]
                as? [String: [[String: Any]]] ?? [:]
            let udid: String
            if let existing = devices[runtimeID]?.first(where: {
                ($0["name"] as? String) == name && ($0["isAvailable"] as? Bool) == true
            }), let id = existing["udid"] as? String {
                udid = id
            } else {
                udid = try simctl(["create", name, type.id, runtimeID]).output
            }
            let simulator = Simulator(udid: udid, name: name)
            if boot { try simulator.boot() }
            return simulator
        }

        /// SwiftBook's simulators that exist, with the device and pool number each is for, as
        /// ``dedicated(for:number:boot:)`` names them.
        static func pool() -> [(simulator: Simulator, device: Device, number: Int)] {
            let devices =
                (try? simctlJSON(["list", "devices", "--json"]))?["devices"]
                as? [String: [[String: Any]]] ?? [:]
            let types = [Device.iphone, .ipad, .tv].compactMap { device in
                (try? deviceType(for: device)).map { (device, $0.name) }
            }
            return devices.values.joined().compactMap { entry in
                guard let name = entry["name"] as? String, let udid = entry["udid"] as? String,
                    let match = name.firstMatch(of: /^SwiftBook (.+?)(?: #(\d+))? \(/),
                    let device = types.first(where: { $0.1 == match.1 })?.0
                else { return nil }
                let number = match.2.flatMap { Int($0) } ?? 1
                return (Simulator(udid: udid, name: name), device, number)
            }
        }

        /// SwiftBook's simulators on a runtime other than the newest of their platform. Runs
        /// never lease them again, so they only take up disk; they're left behind when a runtime
        /// update installs a newer one.
        package static func stale() -> [Simulator] {
            guard
                let runtimes = (try? simctlJSON(["list", "runtimes", "--json"]))?["runtimes"]
                    as? [[String: Any]],
                let devices = (try? simctlJSON(["list", "devices", "--json"]))?["devices"]
                    as? [String: [[String: Any]]]
            else { return [] }
            let current = Set(
                ["iOS", "tvOS"].compactMap { newest(of: runtimes, platform: $0)?.identifier })
            let names = Set(pool().map(\.simulator.name))
            return devices.filter { !current.contains($0.key) }.values.joined()
                .compactMap { entry in
                    guard let name = entry["name"] as? String, names.contains(name),
                        let udid = entry["udid"] as? String
                    else { return nil }
                    return Simulator(udid: udid, name: name)
                }
                .sorted { $0.name < $1.name }
        }

        /// Boots the simulator if it isn't already, and waits until it's ready.
        package func boot() throws {
            // `bootstatus -b` boots if needed and waits for the device to finish booting.
            _ = try Self.simctl(["bootstatus", udid, "-b"])
        }

        /// Whether the simulator is booted.
        package var isBooted: Bool {
            let devices =
                (try? Self.simctlJSON(["list", "devices", "--json"]))?["devices"]
                as? [String: [[String: Any]]] ?? [:]
            return devices.values.joined().contains {
                ($0["udid"] as? String) == udid && ($0["state"] as? String) == "Booted"
            }
        }

        /// Shuts the simulator down, if it's booted.
        package func shutdown() {
            _ = Shell.run(["xcrun", "simctl", "shutdown", udid])
        }

        /// Shuts the simulator down and erases its contents and settings.
        package func erase() throws {
            shutdown()
            _ = try Self.simctl(["erase", udid])
        }

        /// Installs the app at `app`, replacing any earlier copy.
        package func install(_ app: URL) throws {
            _ = try Self.simctl(["install", udid, app.path])
        }

        /// Launches the installed app with `bundleID`, ending any running copy first, and returns
        /// its process identifier. Its standard error goes to `errorLog`. `environment` is passed
        /// to the app.
        package func launch(bundleID: String, environment: [String: String], errorLog: URL) throws
            -> pid_t
        {
            // simctl passes variables prefixed with SIMCTL_CHILD_ to the app, unprefixed.
            let result = try Self.simctl(
                [
                    "launch", "--terminate-running-process", "--stderr=\(errorLog.path)", udid,
                    bundleID,
                ],
                environment: Dictionary(
                    uniqueKeysWithValues: environment.map { ("SIMCTL_CHILD_\($0)", $1) }))
            // "<bundle ID>: <pid>"
            guard let pid = result.output.split(separator: " ").last.flatMap({ pid_t($0) }) else {
                throw RendererError(
                    description: "simctl launch printed no process ID: \(result.output)")
            }
            return pid
        }

        private static func simctl(_ arguments: [String], environment: [String: String] = [:])
            throws
            -> Shell.Result
        {
            guard let result = Shell.run(["xcrun", "simctl"] + arguments, environment: environment)
            else { throw RendererError(description: "simctl isn't available; install Xcode") }
            guard result.succeeded else {
                throw RendererError(
                    description:
                        "simctl \(arguments.joined(separator: " ")) failed: \(result.error)")
            }
            return result
        }

        private static func simctlJSON(_ arguments: [String]) throws -> [String: Any] {
            let result = try simctl(arguments)
            guard
                let object = try? JSONSerialization.jsonObject(with: result.data) as? [String: Any]
            else {
                throw RendererError(description: "simctl \(arguments.first ?? "") printed no JSON")
            }
            return object
        }
    }
#endif
