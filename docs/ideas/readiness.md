# Readiness: waiting for stories that load asynchronously

> **Status: built, awaiting review.** It refines the P1 `.swiftBookReady(isLoaded)` idea in [story-metadata.md](story-metadata.md). [As built](#as-built) notes where the build differs from the sketch below.

## The problem

SwiftBook captures a render once it holds still: 2 identical captures 16 ms apart when emulated, 3 at 50 ms through the window server. A story that loads asynchronously can hold still before it has loaded, and is captured too early.

The first case is a Safari extension popup (plain HTML and JS) in a `WKWebView`, with a stubbed `browser` object, one preview per popup state. A spike on 0.8.1 found that emulated capture draws a `WKWebView` correctly, but a file load stays blank for about 8 frames (about 130 ms) before its first paint. Settling passes at once, on the blank page. The popup then draws in stages, as each stubbed reply arrives. The host knows exactly when it has finished drawing: the page posts a message once every reply is answered and a frame has painted. SwiftBook has no way to be told.

The same shape fits `.task` loads, `AsyncImage` with a stubbed loader, and any view whose completion its own code can observe.

## Recommendation: a readiness flag

Add one story-metadata option, the first, through the `.swiftBook(...)` modifier [vision.md](../vision.md#opting-in-and-configuring) settles on:

```swift
#Preview("Popup (signed in)", traits: .fixedLayout(width: 360, height: 520)) {
    @Previewable @State var drawn = false
    PopupHost(state: .signedIn, onDrawn: { drawn = true })
        .swiftBook(.ready(drawn))
}
```

- A render waits until every `.ready` flag in the story is true, then settles as usual. A story with no flag doesn't wait.
- A flag that never turns true fails the render, naming the story and each flag still false. It never passes.
- Xcode's canvas ignores it, like all metadata.

### Compared with the alternatives

| Option | Verdict |
|---|---|
| `SwiftBookConfiguration.settling` holds (about 1 s per popup story) | Keep for views SwiftBook can't be told about, such as `PDFView`'s tiles. For the popup it's a guess on timing, adds a second to every popup render, stretches further under load, and passes a blank page that holds still long enough. Readiness is exact where the view knows. |
| Async closure, `.swiftBook(.ready { await model.load() })` | Not now. It runs the work in a `.task` and sets a flag when it returns, so it can be written on top of the flag later. The popup signals through a callback, which a closure doesn't fit, and a closure would run the load a second time beside the view's own. |
| `.swiftBookReady(_:)`, a modifier of its own | The name in story-metadata.md. Clearer alone, but every later option would want one too, and the vision's single `.swiftBook(...)` modifier is where conflicts between options are caught. |
| SwiftBook detecting `WKWebView.isLoading` | No. It covers only the first paint, not the stages after it, and puts knowledge of particular views into the renderer. |
| A `Binding` or an `Observable` instead of `Bool` | No. The preview owns the state; SwiftBook only reads it. |

## API sketch

In the `SwiftBook` module, which depends only on SwiftUI, so app libraries can link it and `#Preview` bodies in them can use it:

```swift
/// Something SwiftBook reads from a story, which Xcode's canvas ignores.
public struct SwiftBookOption: Sendable {
    /// Waits to capture the story until `isReady` is true.
    ///
    /// Use it for a view that loads asynchronously and knows when it has finished drawing.
    /// SwiftBook waits until every flag in the story is true, then for the render to hold still.
    /// A flag that is still false after 30 seconds fails the render.
    ///
    /// Attach it to a view that is present from the story's first frame: SwiftBook can't wait on
    /// a flag it hasn't seen.
    public static func ready(
        _ isReady: Bool, fileID: String = #fileID, line: Int = #line
    ) -> SwiftBookOption
}

extension View {
    /// Attaches SwiftBook metadata to this view.
    public func swiftBook(_ options: SwiftBookOption...) -> some View
}
```

Each option sets a preference. For readiness, a `package` key in the `SwiftBook` module, which `SwiftBookCore` reads (both are in this package), so the key isn't public API:

```swift
package struct Readiness: Equatable, Sendable {
    /// Where each flag that is still false was attached, as `File.swift:42`.
    package var waiting: [String] = []
    package var flags = 0
}

package enum ReadinessKey: PreferenceKey {
    package static let defaultValue = Readiness()
    package static func reduce(value: inout Readiness, nextValue: () -> Readiness) {
        let next = nextValue()
        value.waiting += next.waiting
        value.flags += next.flags
    }
}
```

The source location costs authors nothing and makes the failure message point at the line.

## Renderer sketch

Both renderers wrap the story view to read the preference into a main-actor box, then gate settling on it:

```swift
let readiness = ReadinessBox()  // @MainActor final class { var value = Readiness() }
let view = story.makeView().pinned(to: environment)
    .onPreferenceChange(ReadinessKey.self) { readiness.value = $0 }
```

To verify when built: that `onPreferenceChange` reports a story's first value, not only later changes. If it doesn't, read it from `backgroundPreferenceValue` instead.

### macOS: `MacRenderer.stableCapture`

One loop, as now, with readiness as one more condition. Emulated and window-server capture share it:

```swift
host.layoutSubtreeIfNeeded()  // reports the story's flags
let timeout = readiness.value.flags > 0
    ? max(hold.timeout(otherwise: timeout), Hold.ceiling) : hold.timeout(otherwise: timeout)
var wasReady = readiness.value.waiting.isEmpty
...
while true {
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let ready = readiness.value.waiting.isEmpty
    if ready, !wasReady {
        // Start settling afresh, as at the start: through the window server, captures lag
        // the drawing by a few frames.
        try await Task.sleep(for: settling.initialDelay)
        previous = nil; matches = 1
    }
    wasReady = ready
    let image = try await capture()
    ...
    if ready, matches >= settling.matches, hold.isSatisfied(...) { return image }
    guard clock.now < deadline || captures < minimumCaptures else {
        throw ready
            ? error("still changing after \(captures) captures over \(timeout)")
            : error("never became ready within \(timeout): waiting on \(waiting)")
    }
    try await Task.sleep(for: settling.interval)
}
```

- Captures taken while not ready never count toward settling, so a flag that turns false again (a reload) puts the render back to waiting.
- Readiness is read just before each capture, after layout and display, so a capture counted as ready shows the state after the flag turned true.
- Waiting means sleeping between captures, as settling already does, so the run loop delivers the web view's script messages and SwiftUI's updates. The capture while waiting could be skipped to save time; keeping it keeps one loop, and it shows in the failure what the story looked like.

### iOS and tvOS: `UIKitRenderer.stableCapture`

The same condition in its loop: reset `stableSince` and `identical` while not ready, and fail with the same message. Two interactions to note:

- The window's layer clock is stopped (`layer.speed = 0`), which freezes Core Animation, not Swift tasks or the run loop. A load's completion still arrives.
- A blank capture still needs `uniformSettling` (1 s) after the flag turns true. That's right: a flag that turns true before the page paints should still not pass a blank page quickly.

### Deadlines and `Hold.ceiling`

A flagged story gets the ceiling (30 s), as a held story does. Waiting longer can't make a wrong capture pass, only make a broken story slower to fail, and loaded machines (CI's 3 cores, or simulators under load averages over 100) load web views slowly. Readiness and settling, and a hold if the story also has one, share that one deadline, with the hold counted from the first capture after the story became ready.

The client's request timeout must outlast it, or the client gives up first and the clear message is lost. `RendererProcess.renderImage` waits 30 s, the same as the ceiling, which already risks this for held stories. Raise it to 60 s with this change.

### Viewer, `swiftbook test`, and `--changed`

- **Viewer:** renders through `RendererServer`, so it waits and fails the same way, with the error in the story's cell. Interactive windows ignore readiness: they're live.
- **`swift test`:** `SwiftBookTesting.verify` calls `MacRenderer.render`, so the failure is the test's issue.
- **`swiftbook test --changed`:** nothing new. The flag is the story's own code, so SwiftImpact sees changes to it, and a never-ready failure renders again next run like any failure. A slow-loading story makes the pool's pace estimate slower, which only recruits renderers sooner.
- **`swiftbook flakes`:** a story whose readiness is right renders identically each time. A flag set before the last stage draws shows up there as a flake, which is the right place to find it.

## Failure modes

| Case | Result |
|---|---|
| A flag never turns true | Fails after 30 s: `Module/Group/Name: never became ready within 30 s: waiting on PopupHost.swift:42`. |
| A flag turns true, then false | Back to waiting; captures don't count until it's true again. |
| A flag turns true before the last stage draws | Settling still requires the render to hold still, so a stage drawn in the next frames is caught. One drawn later is the author's bug, and `flakes` finds it. |
| A flag on a view that appears later, in an `if` or a lazy container | SwiftBook can't see it, so it doesn't wait. Documented: attach flags to a view present from the first frame. Not detectable in general. |
| Xcode's canvas | Ignores the flag and shows the view as it loads, unchanged. |
| A story with a flag and a `settling` hold | Both apply: the hold starts once the story is ready. Allowed, but rarely needed. |

## Docs

- The doc comments above, on `SwiftBookOption.ready` and `swiftBook(_:)`.
- In *Writing Previews That Snapshot Well*, under "Wait for nothing": stories that load asynchronously say when they're ready with `.swiftBook(.ready(…))`; `settling` stays for views that can't say, such as `PDFView`. The `settling` doc comment points to `.ready` the same way.
- The story-metadata.md row links here.

## As built

- **Locations inside `#Preview`.** `#fileID` and `#line` default arguments inside a macro expansion take the macro's location, so a flag attached in a `#Preview` body is named by the `#Preview`'s line. A flag attached in a view's own `body` is named by its own line.
- **Waiting takes no captures.** While a flag is false, the loop sleeps and checks again instead of capturing, and fails on time alone, since `minimumCaptures` counts captures that are never taken.
- `onPreferenceChange` does report a story's first value; `ReadinessTests` depends on it.
- The viewer's background renders still time out after 5 s, as a held story's do. A story that takes longer to become ready renders when selected.
