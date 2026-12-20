# Menu Bar Security Monitor

A macOS menu bar app that tells you when something new is set to run on your
Mac, and shows which apps hold privacy permissions. It runs as your own user,
with no root and no third-party libraries.

It is a learning project: built lesson by lesson, then attacked to find out
what it misses. [What it does not catch](#what-it-does-not-catch) is part of
the result.

## What it does

| Feature | What you get |
|---|---|
| **Startup watching** | A notification when a launch agent or daemon, a shell startup file or a cron job differs from the baseline you accepted |
| **Scan Startup Items** | A table of what starts automatically: the command, when it runs, its signature, whether it is running, and flags such as "unsigned program" |
| **Scan Privacy Permissions** | A table of the apps holding permissions such as Full Disk Access, with their risk and signature |
| **Dashboard** | Listening TCP ports, and failed `sshd` logins from the last hour, refreshed every 30 seconds |

The shield in the menu bar becomes a warning triangle when something needs a
look. Flags are hints, not verdicts.

The app does not remove or disable anything it finds.

## How startup watching works

1. You scan, read the list and **accept it as your baseline**.
2. The app watches the three launch folders and your shell startup files, and
   checks again when one is written to. It also checks every 5 minutes, for
   changes those events do not show, such as a rewritten script or a new cron
   job.
3. You are told about anything new, changed or removed. It compares the plist,
   the program and file arguments by content, so editing a script behind an
   unchanged command still counts.

It also tells you when:

- a launch or shell file appears and vanishes between two checks;
- a shell file is written to, even if it has already been put back;
- the baseline changes without you accepting it, while the app is running;
- a check fails or is incomplete, so that silence does not look like safety.

Files loaded by a shell startup file with `source` or `.` are included, one
level deep, when the name is written out (`~/`, `$HOME/` or a full path), even
if the file does not exist yet.

Your own editor or an installer saving a shell file will also raise an alert.

## What it does not catch

Anything running as you can get past a monitor that also runs as you. These
were found by attacking the app and by independent code review.

| Attack | Why it works |
|---|---|
| Stop the app, make a change, undo it, restart the app | Nothing was watching, and only the current state is compared |
| Stop the app, replace the baseline, restart it | The accepted fingerprint is only held in memory, and the baseline is a file you can write. While the app runs, the swap is reported at the next check |
| Load code through a second level of `source`, a relative name, a variable such as `$ZSH`, or `ZDOTDIR` | Only direct, fully named files are followed |
| Keep a shell file open for writing, change it, and put it back | No write event arrives until the file is closed |
| Swap a folder above a sourced file that is outside your home folder | Only folders below home are matched |
| Use a sourced file whose name has repeated spaces or invisible characters | The app cleans names for display and watches the cleaned one |
| Rewrite a script that a launch item reaches indirectly, such as inside `sh -c` | Only files named as the program or an argument are fingerprinted |
| Add a Login Item | Listing them needs root, so they are not checked |

Keeping a second copy of the fingerprint would not fix the baseline swap: the
same attacker can write both. Stopping these needs something your account cannot
change, such as a root-owned monitor or logs sent to another machine.

## Protecting Full Disk Access

The privacy scan needs Full Disk Access, and whatever the app runs inherits it.
So:

- the app is installed in `/Applications/Utilities`, which only root can write;
- before running a scanner it checks that the installed copy is root-owned,
  matches its signature and uses the hardened runtime;
- scanners get a fixed interpreter path and environment, and the home folder
  comes from the account database, not from `$HOME`.

Turn Full Disk Access on only while auditing: enable it, quit and reopen the
app, scan, then switch it off. Without it the scan says it is incomplete.

## Install

**<ins>Read the source before you install: the install uses `sudo`, and you then give the app Full Disk Access.</ins>**

You need:

- macOS 13 or later for **Launch at Login** (macOS 12 runs the rest);
- Apple's Command Line Tools, for Swift and Python (Xcode is not needed);
- the two scanners, [`pershunt`](https://github.com/djohnson55609/pershunt) and
  [`tccaudit`](https://github.com/djohnson55609/tccaudit), cloned into folders
  next to this one. The build copies them into the app.

```bash
git clone https://github.com/djohnson55609/menu-bar-security.git
git clone https://github.com/djohnson55609/pershunt.git
git clone https://github.com/djohnson55609/tccaudit.git
cd menu-bar-security
scripts/make-app.sh --install
```

This runs the tests, builds and ad-hoc signs the app, and installs it to
`/Applications/Utilities` (asks for your password). Then:

1. Allow notifications when asked.
2. Choose **Launch at Login** from the shield menu. Without it, nothing is
   watching after a restart.
3. Open **Scan Startup Items**, check each entry and accept the baseline.

Run the install again after code changes. macOS may ask you to approve the
login item again, because an ad-hoc signature changes with each build.

Reading the system log for failed logins needs an administrator account.

## Development

```bash
swift test
scripts/make-app.sh
```

The first runs the app's tests. The second also builds `./build/`, without
installing. The scans refuse to run from anywhere but the installed copy, so
under `swift run` only the dashboard works.

| Part | Role |
|---|---|
| `AppDelegate` | Menu bar item, menu and dashboard |
| `StartupWatch`, `FolderWatcher`, `ShellFiles` | What is watched and when to check |
| `PersistenceMonitor` | Decides what is worth a notification |
| `Baseline` | Saves what you accepted and compares against it |
| `StartupScan`, `PrivacyScan`, `ScriptRunner` | Run the bundled scanners and read their JSON |
| `AppGuard` | Refuses to run scanners from a copy that could have been changed |
| `SecurityCheck` | Listening ports and failed logins |

The [`lessons`](lessons) folder holds the hands-on exercise behind each stage,
ending with the attacks in [lesson 5](lessons/05-attack-it.md).

## License

MIT. See [`LICENSE`](LICENSE).
