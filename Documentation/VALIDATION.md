# Validation

## Bug review — 2026-10-10

- All **46 XCTest tests pass**: 11 preset/feed/cache tests, 3 app-state tests, 8 input integration tests, and 24 GestureKit tests. The release configuration compiles successfully.
- Regression tests reproduced staggered taps being rejected, malformed contacts becoming taps, stale defaults returning on the second launch after an update, and small three-finger pinches also firing a tap. These failures now pass.
- Three-finger clicks and taps respect per-app disabling. Tap clicks use Quartz cursor coordinates. Physical clicks cancel tap recognition, including in tap-only mode.
- Intercepted clicks preserve their original button, modifiers, and click count across settings changes; drags are translated consistently, and stopping input releases the synthetic button.
- Enabling a removed app restores its saved settings. Cache files record the build that downloaded them. The Apps list refreshes after remote presets change.
- Resuming while Accessibility is unavailable clears input suspension so permission can restart input later. Action execution rechecks its target and gesture generation immediately before sending a command.
- Validation covers deterministic input replay, generated mouse events without posting them, persistence, and compilation. Physical trackpad timing, sleep/wake, live Accessibility routing, and calibration still need hands-on validation. These changes have not been distributed in a new release.

## Release validation — 2026-09-21

## Automated

- Root Swift package: **9 passing XCTest tests** for presets, signed remote defaults, shortcut parsing, safe fallback behavior, and reversible app removal.
- Gesture/app state package: **3 passing XCTest tests** for pause and undo behavior.
- GestureKit: **19 passing XCTest tests**.
- Total: **33 tests, zero failures**.
- Release app successfully compiled for macOS 14 with Xcode 27 / Swift 6.4.
- `codesign --verify --deep --strict` and stapler validation pass on the `0.2.25 (28)` Developer ID-signed bundle with hardened runtime and secure timestamps, including the embedded Sparkle framework.
- `Info.plist` declares `LSUIElement = true`, so the app stays out of the Dock, plus a Sparkle appcast URL and public update key.
- The signed defaults feed was generated from the bundled presets and verified with Sparkle’s signing tool. Feed-parser tests reject tampering, unknown actions, and future-only builds.
- Daily defaults checks use `paularterburn.com`'s Cloudflare Worker proxy, which returns only the exact signed feed and signature from GitHub Raw; the app retains GitHub Raw as a verified fallback.

## Product and UI checks

- The current app build opens with the Accessibility requirement above its Gestures / Apps / General tabs. It has no ambiguous “Setup needed” pill.
- Its menu-bar menu sends a person without permission to the setup screen instead of trying to pause inactive gestures.
- The setup steps explain the macOS-owned toggle and open the exact Accessibility pane. They do not promise the app can grant its own permission.
- The Gestures screen provides the requested two- or three-finger pinch/spread choice below Haptic feedback.
- ChatGPT, Maps, and Chrome defaults are present: `⌘B` / `⌘⌥B`, `⌘⌃S`, and `⌘⇧L` / `⌃G` respectively.
- The General screen describes Sparkle updates and signed daily defaults rather than a local-development preview.
- The public landing page was visually checked at desktop size and a 390 px phone viewport. Its product images are captures of the current app build.

## Distribution status

- The `0.2.25` build was accepted by Apple’s Notary service and stapled. Its GitHub Release archive is Sparkle-signed and listed in the repository appcast.
- The repository includes a public appcast and signed defaults feed. The app reads those exact files over GitHub's raw HTTPS content service; GitHub Pages is an optional human-readable mirror.
- The product page download buttons link straight to the latest DMG. Optional tips go through `https://paularterburn.com/even-more-gestures/tip/`, which redirects to a Stripe Payment Link. The app's Settings links to the same page and has no payment code.

## Limits needing real-device validation

- Built-in and Magic Trackpad calibration, false-trigger rate, and sensitivity across slow/fast gestures, palms, typing, sleep/wake, and multiple displays.
- Physical Intel hardware coverage. Releases are universal (arm64 + x86_64) and the test suite passes on x86_64 under Rosetta, but the app has only been exercised on Apple silicon macOS 27.
- Live verification of every bundled menu path as app versions change.
- Idle CPU, memory, latency, and energy measurements.

The private multitouch framework and assistive Accessibility API make this a direct-download app, not a Mac App Store app. The test suite establishes deterministic recognition behavior; it does not synthesize physical trackpad input.
