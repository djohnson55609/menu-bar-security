# Live detection app

Extend the menu bar app so both scans run from buttons, and new persistence is
reported as it appears.

## Decisions (2026-12-12)
- Build on this app; `pershunt` and `tccaudit` do the scanning (their `--json`,
  `--save-snapshot` and `--diff`). Do not rewrite their logic in Swift.
- Full Disk Access is on only while auditing. When it is off, the app says the
  privacy scan was skipped and offers to open the settings page.
- Live detection watches files (FSEvents). No root, no eslogger for now.
- The app only reads. It never removes or changes what it finds.

## Design
- The build script copies both tools into the app's Resources.
- The app runs `/usr/bin/python3 -E -s -B <tool>.py --json`. Not `-I`: on
  Python 3.9 it drops the script's folder, so the tools cannot import themselves.
- Install to `/Applications`, owned by root, so that another program cannot
  swap the scripts and borrow Full Disk Access while it is on.
- Watched: `~/Library/LaunchAgents`, `/Library/LaunchAgents`,
  `/Library/LaunchDaemons`. A change triggers `pershunt --only launchd --diff`
  against the accepted baseline, then a notification.
- Scan output holds names and paths from the machine: show it as plain text.

## Lessons
1. Run the persistence scan from the app
2. Run the privacy scan from the app: the skipped state, Full Disk Access, root-owned install
3. Baseline: accept what is there, mark items New or Changed, add a "running now" column
4. Watch the launch folders and notify
5. Attack it: what it misses, then README and write-up

Each lesson: try it by hand, then code test-first, a real run, an independent
review, fixes, commit.

## Known limits
- Login Items need root and will show as skipped.
- File watching cannot say which program made a change.
- A program running as you could edit the baseline.
