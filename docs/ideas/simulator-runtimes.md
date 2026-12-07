# Choosing simulator runtimes

SwiftBook's simulators run the newest installed runtime of their platform, 27 or later (`Simulator.runtime(for:)`; see "The newest runtime only" in `site/SwiftBookTesting.docc/Devices.md`). That keeps one run, and one Mac's runs, on one OS with no configuration. It's the right default for now, but it gives a project no control:

- **The OS follows each Mac's installs.** An Xcode or runtime update moves every run to the new OS without a word, and two Macs with different runtimes render on different OSes. The zoo's Apple TV references were recorded on tvOS 27.0. They now render on 27.2, where `Hazards/Liquid Glass (tv.light)` fails.
- **One OS per platform.** A story that renders differently across OS versions, such as one around an API or appearance change between releases, can't be tested on each version.

## Proposal

Let a project choose runtimes in `SwiftBookConfiguration`, keeping the newest installed one as the default when it doesn't:

- **Pin:** one runtime per platform, such as iOS 27.2. Every Mac and CI render on the OS the references were recorded on, and moving to a new OS becomes a deliberate step, made with a re-record. A run on a Mac without that runtime fails, and names the runtime to install.
- **Matrix:** several runtimes for a platform, each its own device in a run, such as `iphone@26.2` beside `iphone`, with references kept apart by OS. A story could opt into the matrix, so only the few that need several OSes pay for it.

## Open questions

- **Naming:** by version (`27.2`), which can match two runtimes, the general one and a device-specific one such as `iOS-27-2-iPhone19-4`, or by build, which is exact but changes with each beta.
- **References:** where a matrix device's references live, and whether a story that renders the same on every OS can share one reference.
- **`--changed`:** past results are per device, so each matrix entry needs its own.
- **The pool:** a pinned or matrix runtime's simulators join the pool as their own sets. `swiftbook doctor`'s "Old simulators" check should count every configured runtime as in use, not only the newest.
