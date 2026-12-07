# Declared inputs for `--changed`

> **Status: built** as `.swiftBook(.reads(_:))`, the option below. Paths are recorded relative to the repository, and a directory counts every file in it but hidden ones. Runs without `--changed` on a device with past results now record too. Discovery and the `WKWebView` warning remain open.

`swiftbook test --changed` picks snapshots by the Swift code they ran (see
`site/SwiftBookTesting.docc/RenderingWhatChanged.md`). It can't see files a story reads. FulbloomFinance's Safari extension popup previews load `popup.html`, `popup.js`, and `popup.css` from the source tree into a `WKWebView`, so a JS- or CSS-only change re-renders nothing. Its `scripts/ci` hashes those files and drops `--changed` when the hash changes.

## Proposal

Let a story name the files it reads, and fold their contents into each snapshot's past result, so a change to one re-renders exactly the stories that read it, with the reason "an input file changed".

Two places to declare them:
- **On the story:** `.swiftBook(.reads(url))`, another `SwiftBookOption`. It's reported through a preference, like readiness, so the renderer learns it during the render that records the snapshot's coverage. It names files next to the code that reads them, and follows the view into every story that uses it.
- **In `SwiftBookConfiguration`:** a map from story (or group) to paths. It needs no render to learn, but drifts from the code.

The option fits better; `SwiftBookOption` was built to grow this way.

## Open questions

- **Paths:** absolute `URL`s from `#filePath`, or paths relative to the package root. The recorded result should store package-relative paths, so results survive moving the checkout.
- **Directories:** hash a directory's files recursively, or require files.
- **Discovery instead of declaration:** recording file reads during a render (`open`/`stat` interposition, or `NSBundle`/`Data(contentsOf:)` hooks) would also cover resources, the larger gap in "What it can't see". It's heavier and misses reads in other processes, such as WebKit's.

## Related: warn about `WKWebView`

Emulated capture misdraws `WKWebView` layers (an 8 px dot blown up over text, a missing section in dark mode). The docs suggest showing `takeSnapshot`'s image. A renderer could also warn when a captured hierarchy contains a `WKWebView` under emulated capture.
