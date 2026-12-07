# Choosing simulator runtimes

Simulators run the newest installed runtime of their platform (`Simulator.dedicated`), and have since
045752d. That's the right default for now: it needs no setup, it matches the SDK the renderer builds
against, and a pool never mixes OS versions. It's also all the control there is.

## What newest-only costs

- **The OS follows each Mac.** Installing a runtime moves every run to it at once, and references
  recorded on the old one start failing, as the zoo's tvOS 27.0 references did on 27.2. Two Macs
  with different runtimes disagree.
- **One OS per platform.** There's no way to test a story on two OS versions, which matters for
  behavior that changed between them: a layout, a material such as Liquid Glass, or an API that's
  new or fixed in one.

## Directions

- **Pin a runtime per platform**, such as iOS 27.2, with unset meaning newest. Moving to a new OS
  becomes a deliberate step, taken with a re-record. The CLI picks a simulator before any renderer
  runs, so the pin must be something it reads itself, such as an environment variable or
  `--runtime`, not `SwiftBookConfiguration`, which only the renderer reads. A run on a Mac without
  the runtime should fail with an install hint.
- **Matrix testing.** Render some stories, or all, on several runtimes. References would need the
  OS in their variant name, as they already carry the device and appearance, and the pool and
  `--changed`'s past results would need a key per runtime. A story could opt in with a
  `SwiftBookOption`, so only stories that differ by OS pay for it.
- **Follow the references.** Choose the runtime their metadata recorded. Automatic, but ambiguous
  when they come from several versions, and it never moves forward on its own.

Any free simulator whatever its runtime, as the pool did before 045752d, is out: results would
depend on which simulator a run leased.
