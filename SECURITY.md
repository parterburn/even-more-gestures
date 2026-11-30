# Security policy

## Supported versions

Only the latest release gets security fixes. Even More Gestures updates itself through Sparkle, so a fix ships as a new release rather than a patch to an older one. If you are on an older version, update from the menu-bar app or download the [latest release](https://github.com/parterburn/even-more-gestures/releases/latest).

## Reporting a vulnerability

Please report privately through GitHub: open the [Security tab](https://github.com/parterburn/even-more-gestures/security) and choose **Report a vulnerability**. Do not open a public issue or pull request for a security problem.

Include the app version, your macOS version, and steps to reproduce. A proof of concept helps but is not required.

## What to expect

This is a one-person project, so timelines are targets, not guarantees:

- Acknowledgement within 7 days.
- An initial assessment within 14 days.
- For a confirmed issue, a fix in a new release, followed by a published advisory that credits you unless you'd rather stay anonymous.

Please give me a reasonable chance to ship a fix before you disclose publicly.

## In scope

- **macOS permissions.** The app holds Accessibility permission to trigger commands in the foreground app, and uses an event tap that macOS may gate behind Input Monitoring. Any way to abuse those grants, read input beyond trackpad gestures, or act on an app other than the one in front is in scope.
- **Signed defaults feed.** The app downloads [`docs/defaults/stable.json`](docs/defaults/stable.json) and accepts it only with a valid signature, falling back to the bundled defaults or the last verified copy. Bypassing that check, or getting an unsigned or downgraded feed accepted, is in scope.
- **App updates.** Releases are Developer ID-signed, notarized, and signed with the Sparkle update key, and are served through [`docs/appcast.xml`](docs/appcast.xml). Anything that gets the app to install an update that wasn't signed that way is in scope.
- **Website preset loader.** The [product page](https://paularterburn.com/even-more-gestures/) fetches the app's presets file from this repository and renders it. Script injection or other unsafe handling of that data is in scope.

## Out of scope

- Issues that require an attacker who already has admin rights or code execution on the Mac.
- Bugs in macOS, Sparkle, or BetterTouchTool themselves. Please report those upstream, but tell me if Even More Gestures makes them exploitable.
- Gesture bugs that have no security impact. Those can go in a regular issue.
