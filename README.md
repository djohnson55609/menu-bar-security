# Menu Bar Security Monitor

A tiny macOS menu bar app that runs security checks and shows the results.

## Status

🚧 Early scaffold / feature-in-progress.

## What it does

- **Menu bar status item** with a shield icon (or warning icon when there are failed auth attempts).
- **Run Security Check…** — runs the full check and opens the dashboard.
- **Open Dashboard** — opens the dashboard window any time.
- **Clear Alerts** — dismisses the current failed-auth alerts.
- **Real-time monitoring** — automatically re-runs the check every 30 seconds in the background and updates the status item / dashboard.
- **Richer checks**:
  - Listening TCP ports for all processes, including root-owned ones (via `netstat -anv`).
  - Failed sshd authentication attempts from the last hour (via `log show --style json --predicate 'process BEGINSWITH "sshd"'`), de-duplicated across checks and kept for an hour.
- **Dashboard window** — shows listening ports and failed auth attempts, with a "Run Security Check" button.

## How it works

1. `AppDelegate` owns the `NSStatusItem`, the auto-refresh timer, and the dashboard window. Checks run on a background queue; the UI is updated on the main thread.
2. `SecurityCheck` runs `netstat` (listening ports) and `/usr/bin/log show` (failed auth) with a timeout, then combines results into a `SecurityReport`.
3. `AlertTracker` accumulates failed auth attempts across checks so alerts don't vanish on the next refresh.
4. `ListeningPort` models a listening endpoint; `FailedAuthAttempt` models an auth failure.

## Building / running

No Xcode required — SwiftPM + Command Line Tools is enough:

```bash
cd /Users/alice/Projects/menu-bar-security
swift build
swift run MenuBarSecurityMonitor
```

### As a real menu bar app (recommended)

```bash
scripts/make-app.sh            # tests, release build, ./build/MenuBarSecurityMonitor.app (ad-hoc signed)
scripts/make-app.sh --install  # installs to /Applications/Utilities (asks for your password)
```

Then choose **Launch at Login** from the menu bar icon (macOS 13+; only shown when running as an `.app`).
If macOS asks for approval, allow it under System Settings → General → Login Items.
Re-run `--install` after code changes; macOS may ask you to re-approve the login item since ad-hoc signatures change on each build.

> Note: requires macOS 12+ and a display (GUI). Reading the system log requires an administrator account;
> otherwise the dashboard shows that failed-auth data is unavailable.

The startup and privacy scans only run from the installed app in
`/Applications/Utilities`, so under `swift run` they refuse.

## Tests

Tests use Swift Testing, which ships with the Command Line Tools (Swift 6+), so no Xcode is needed:

```bash
swift test
```
