# Lesson 1: What the app will see

An app does not start programs the way your Terminal does: it has a nearly empty
environment and reads the tool's output as data. Try that by hand first.

Run these in Terminal, with Full Disk Access off.

## Part 1: The scan as you know it

```
cd ~/Projects/pershunt
```

```
python3 pershunt.py --brief --only launchd
```

## Part 2: The scan as an app would run it

`env -i` starts the program with an empty environment.

```
env -i HOME="$HOME" /usr/bin/python3 -E -s -B pershunt.py --only launchd --json
```

## Part 3: See why one safety option cannot be used

```
env -i HOME="$HOME" /usr/bin/python3 -I -B pershunt.py --only launchd --json
```

## Questions
1. In the JSON, which fields would you want in a results table?
2. What does the error in Part 3 say, and why would that happen?
3. Which entry in Part 1 would you not recognise if you saw it in an alert?

## Paste back
Your answers. You do not need to paste the scan output.

## What we found (2026-12-12)
- The table needs: name, the full command, when it runs, which account, signature, flags, and later whether it is new.
- `-I` removes the script's own folder from Python's search path, so `pershunt` cannot import its other files. The app uses `-E -s -B`.
- A signature describes the program only. A backup script run by `/bin/bash` shows `apple`, and so would an attacker's script. Always read the whole command.
- A root-only plist shows as unreadable without `sudo`. The app cannot see what is inside it.

## Part 4: Run it from the app

```
cd ~/Projects/menu-bar-security
```

```
scripts/make-app.sh --install
```

Click the shield in the menu bar, then **Scan Startup Items...**. Compare the table with Part 1.

## Review findings (2026-12-12)
- One plist with a deeply nested `Label`, droppable by any program running as you, crashed the launch item scan and hid every item. Fixed in `pershunt`: a bad file is now reported, and the rest are still scanned.
- A failed check now says `INCOMPLETE` first. "0 flagged" must never mean "did not look".
- Long commands show their length, and selecting a row shows all of it. A middle-truncated cell can hide a payload.
- The scanner gets a fixed `PATH` and environment, so a planted `codesign` cannot fake signatures.
- Closing one window no longer disturbs the other.
- Left for later (low): `cron` reports nothing, not "skipped", if `crontab` itself fails.
