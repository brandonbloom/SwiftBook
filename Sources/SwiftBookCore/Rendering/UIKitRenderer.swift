#if os(iOS) || os(tvOS)
    import SwiftUI
    import UIKit

    /// Renders stories on iOS and tvOS by hosting them in a window of the renderer app.
    ///
    /// Needs a real app process with a window scene: in a test bundle without a host app,
    /// `drawHierarchy` draws nothing. On iOS, the app's scene rotates to each story's
    /// orientation, so the app must allow every orientation.
    @MainActor package enum UIKitRenderer {
        /// The device this process renders as.
        package static var device: Device {
            #if os(tvOS)
                .tv
            #else
                UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
            #endif
        }

        /// Renders `story` once it's ready and stable: every readiness flag true, then two
        /// consecutive captures identical.
        ///
        /// Throws ``AdapterError`` if the story can't be read and ``RenderError`` if it never
        /// settles within `timeout`, isn't ready within ``Hold/ceiling``, or has an unusable
        /// size.
        package static func render(
            _ story: Story, in environment: RenderEnvironment, timeout: Duration = .seconds(2)
        ) async throws -> Snapshot {
            // One render at a time: each sets process-wide state (the time zone).
            let previous = queue
            let current = Task { @MainActor () throws -> Snapshot in
                await previous.value
                return try await renderAlone(story, in: environment, timeout: timeout)
            }
            queue = Task { _ = try? await current.value }
            return try await current.value
        }

        private static var queue = Task<Void, Never> {}

        private static func renderAlone(
            _ story: Story, in environment: RenderEnvironment, timeout: Duration
        ) async throws -> Snapshot {
            func error(_ problem: String) -> RenderError {
                RenderError(story: story.id, problem: problem)
            }
            guard
                let scene = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene }).first
            else { throw error("the renderer app has no window scene") }

            let processTimeZone = ProcessTimeZone.set(environment.timeZoneIdentifier)
            defer { ProcessTimeZone.restore(processTimeZone) }
            UIView.setAnimationsEnabled(false)
            try await waitUntilActive(scene, error: error)

            #if os(iOS)
                // The story's orientation, or portrait. The whole scene rotates, as the device
                // would.
                try await rotate(scene, to: story.orientation ?? .portrait, error: error)
            #endif

            let view = AnyView(try await story.makeView().pinned(to: environment))
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = environment.appearance == .dark ? .dark : .light
            window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(
                environment.dynamicTypeSize)
            window.traitOverrides.layoutDirection =
                environment.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
            // Stop the window's clock before any content arrives, so every animation, such as an
            // indeterminate ProgressView's spin, stays on its first frame. Core Animation runs
            // animations out of process, so disabling UIKit's animations isn't enough.
            window.layer.speed = 0
            window.layer.timeOffset = 0
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }

            let readiness = ReadinessBox()
            let host = UIHostingController(rootView: readiness.reporting(view))
            let size: CGSize
            switch story.layout {
            case .device:
                // The whole screen, with the device's safe areas, as in Xcode's canvas.
                size = scene.effectiveGeometry.coordinateSpace.bounds.size
            case .fixed(let width, let height):
                host.safeAreaRegions = []
                size = CGSize(width: width, height: height)
            case .sizeThatFits:
                // Without this, the safe area inflates the measured size.
                host.safeAreaRegions = []
                let screen = scene.effectiveGeometry.coordinateSpace.bounds.size
                let fitting = host.sizeThatFits(in: screen)
                size = CGSize(
                    width: fitting.width > 0 && fitting.width.isFinite
                        ? fitting.width : screen.width,
                    height: fitting.height > 0 && fitting.height.isFinite
                        ? fitting.height : screen.height)
            }
            guard size.width > 0, size.height > 0, size.width <= 4096, size.height <= 4096 else {
                throw error("unusable canvas \(size)")
            }
            let scale = environment.scale
            let canvas = CGSize(
                width: (size.width * scale).rounded(.up) / scale,
                height: (size.height * scale).rounded(.up) / scale)
            window.frame = CGRect(origin: .zero, size: canvas)
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            #if os(tvOS)
                // tvOS has no system background color; its windows are black or white.
                host.view.backgroundColor = environment.appearance == .dark ? .black : .white
            #else
                host.view.backgroundColor = .systemBackground
            #endif

            let image = try await stableCapture(
                of: window, scale: scale, timeout: timeout,
                hold: Hold(duration: ProjectConfiguration.hold(for: story.id)),
                readiness: readiness, error: error)
            let os = ProcessInfo.processInfo.operatingSystemVersion
            let device = Self.device
            var snapshot = Snapshot(
                story: story.id, device: device, environment: environment, image: image,
                metadata: SnapshotMetadata(
                    story: story.id.description, device: device.rawValue,
                    platform: device == .tv ? "tvOS" : "iOS",
                    osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                    scale: scale, appearance: environment.appearance.rawValue,
                    locale: environment.localeIdentifier, timeZone: environment.timeZoneIdentifier,
                    dynamicTypeSize: String(describing: environment.dynamicTypeSize),
                    layoutDirection: String(describing: environment.layoutDirection),
                    swiftBookVersion: SwiftBookInfo.version,
                    tint: ProjectConfiguration.tintDescription(in: environment.appearance)))
            snapshot.glassRegions = glassRegions(
                in: window, scale: scale, width: image.width, height: image.height)
            snapshot.inputs = readiness.inputs.sorted()
            return snapshot
        }

        /// How far glass's noise reaches past it, as insets that grow its frame: 4 points around
        /// its edges, and 24 below for the soft shadow it casts. The shadow under a tvOS tab bar
        /// varied by ΔE 1 in a strip 8–16 points below the bar, in 1 render in 5.
        static let glassOutsets = UIEdgeInsets(top: -4, left: -4, bottom: -24, right: -4)

        /// Where `window` has Liquid Glass, in the capture's pixels: every visible backdrop layer
        /// with filters, which is how glass samples what's behind it, grown by ``glassOutsets``
        /// to cover its edges and shadow. The render server draws these in a few states from run
        /// to run.
        static func glassRegions(in window: UIWindow, scale: Double, width: Int, height: Int)
            -> [ImageDiff.PixelRect]
        {
            var regions: [ImageDiff.PixelRect] = []
            func visit(_ layer: CALayer) {
                guard !layer.isHidden, layer.opacity > 0 else { return }
                if NSStringFromClass(type(of: layer)) == "CABackdropLayer",
                    !(layer.filters ?? []).isEmpty, !layer.bounds.isEmpty
                {
                    let frame = layer.convert(layer.bounds, to: window.layer).inset(
                        by: glassOutsets)
                    let x = max(Int((frame.minX * scale).rounded(.down)), 0)
                    let y = max(Int((frame.minY * scale).rounded(.down)), 0)
                    let maxX = min(Int((frame.maxX * scale).rounded(.up)), width)
                    let maxY = min(Int((frame.maxY * scale).rounded(.up)), height)
                    if maxX > x, maxY > y {
                        regions.append(.init(x: x, y: y, width: maxX - x, height: maxY - y))
                    }
                }
                layer.sublayers?.forEach(visit)
            }
            visit(window.layer)
            return regions
        }

        /// How long a newly launched renderer app may take to become active.
        static let activationTimeout = Duration.seconds(10)

        /// Waits until `scene` is in the foreground and active.
        ///
        /// A renderer's first requests can arrive while the system is still launching its app,
        /// with the scene inactive for about a second. The render server draws Liquid Glass
        /// differently until then: on tvOS 27.2, a sidebar's glass blurs the content behind it
        /// far more than it does once the app is active. So the first stories a renderer drew
        /// differed from the same stories drawn later.
        private static func waitUntilActive(
            _ scene: UIWindowScene, error: (String) -> RenderError
        ) async throws {
            let deadline = ContinuousClock.now + activationTimeout
            while scene.activationState != .foregroundActive {
                guard ContinuousClock.now < deadline else {
                    throw error("the renderer app didn't become active")
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        #if os(iOS)
            /// Rotates `scene` to `orientation` and waits until it has.
            private static func rotate(
                _ scene: UIWindowScene, to orientation: StoryOrientation,
                error: (String) -> RenderError
            ) async throws {
                let (mask, target): (UIInterfaceOrientationMask, UIInterfaceOrientation) =
                    switch orientation {
                    case .portrait: (.portrait, .portrait)
                    case .portraitUpsideDown: (.portraitUpsideDown, .portraitUpsideDown)
                    case .landscapeLeft: (.landscapeLeft, .landscapeLeft)
                    case .landscapeRight: (.landscapeRight, .landscapeRight)
                    }
                guard scene.effectiveGeometry.interfaceOrientation != target else { return }
                RendererOrientation.allowed = mask
                for window in scene.windows {
                    window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
                let deadline = ContinuousClock.now + .seconds(3)
                while scene.effectiveGeometry.interfaceOrientation != target {
                    guard ContinuousClock.now < deadline else {
                        throw error("the device didn't rotate to \(orientation)")
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
        #endif

        /// How long a capture that's all one color must hold before it counts as settled: a
        /// blank capture may come before a presentation, such as a sheet, has drawn.
        static let uniformSettling = Duration.seconds(1)

        /// Captures to take before a render counts as still changing, however long they take:
        /// on a loaded machine, one capture can take the whole timeout.
        static let minimumCaptures = 5

        /// Whether every pixel of 32-bit `pixels` is the same: whether the buffer equals itself
        /// shifted by one pixel. `memcmp` keeps this fast in the debug builds renderers use,
        /// where a Swift loop over millions of pixels takes seconds.
        static func isUniform(_ pixels: Data) -> Bool {
            guard pixels.count > 4 else { return true }
            return pixels.withUnsafeBytes { buffer in
                memcmp(buffer.baseAddress!, buffer.baseAddress! + 4, buffer.count - 4) == 0
            }
        }

        /// Captures `window` once it's ready and holds still: every flag in `readiness` true, then
        /// two captures in a row identical, held for long enough for what the capture shows, and
        /// as `hold` needs.
        private static func stableCapture(
            of window: UIWindow, scale: Double, timeout: Duration, hold: Hold,
            readiness: ReadinessBox, error: (String) -> RenderError
        ) async throws -> CGImage {
            let start = ContinuousClock.now
            var timeout = hold.timeout(otherwise: timeout)
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            var previous: Data?
            var previousTime = start
            // When the current run of identical captures began, and how many it has.
            var stableSince: ContinuousClock.Instant?
            var identical = 1
            var captures = 0
            while true {
                window.layoutIfNeeded()
                // A story with readiness flags may wait as long as a held story may settle:
                // waiting longer can't pass a wrong capture, only fail a broken story later.
                if readiness.value.flags > 0 { timeout = max(timeout, Hold.ceiling) }
                let deadline = start + timeout + uniformSettling
                guard readiness.value.isReady else {
                    // Captures don't count until it's ready, so none are taken.
                    previous = nil
                    stableSince = nil
                    identical = 1
                    guard ContinuousClock.now < deadline else {
                        throw error(readiness.problem(after: timeout))
                    }
                    try await Task.sleep(for: .milliseconds(16))
                    continue
                }
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image {
                    _ in
                    _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let now = ContinuousClock.now
                captures += 1
                // Normalize to 8-bit sRGB, like macOS captures.
                guard let cgImage = image.cgImage, let normalized = try Bitmap(cgImage).image(),
                    let pixels = normalized.dataProvider?.data as Data?
                else { throw error("capture has no pixels") }
                if pixels == previous {
                    let since = stableSince ?? previousTime
                    stableSince = since
                    identical += 1
                    let needed = Self.isUniform(pixels) ? uniformSettling : .zero
                    if now - since >= needed,
                        hold.isSatisfied(stable: now - since, identical: identical)
                    {
                        return normalized
                    }
                } else {
                    stableSince = nil
                    identical = 1
                }
                previous = pixels
                previousTime = now
                guard now < deadline || captures < minimumCaptures else {
                    throw error("still changing after \(captures) captures over \(timeout)")
                }
                try await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    #if os(iOS)
        /// The orientations the renderer app allows right now: only the one being rendered, so a
        /// requested rotation sticks.
        @MainActor package enum RendererOrientation {
            package static var allowed: UIInterfaceOrientationMask = .portrait
        }
    #endif
#endif
