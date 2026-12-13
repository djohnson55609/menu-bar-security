# Lesson 2: The privacy scan, and who can borrow its access

`tccaudit` needs Full Disk Access. Whatever the app runs inherits it, including
the Python scripts inside the app. Before building that, find out who could
change those scripts.

Keep Full Disk Access off for this whole lesson. Run these in Terminal.

## Part 1: The scan as the app will see it

```
cd ~/Projects/tccaudit
```

```
env -i HOME="$HOME" /usr/bin/python3 -E -s -B tccaudit.py --brief
```

## Part 2: Who can replace an installed app?

```
ls -lde /Applications /Applications/Utilities
```

```
id -Gn
```

Question 1: in which of these two folders could a program running as you rename
an app and put another in its place, without your password?

## Part 3: Change a script inside a copy of the app

```
mkdir ~/l2-lab
```

```
cp -R ~/Applications/MenuBarSecurityMonitor.app ~/l2-lab/copy.app
```

macOS knows an app by its "designated requirement". Note what it is:

```
codesign -d -r- ~/l2-lab/copy.app
```

Now alter one of the scripts, the way an attacker would:

```
echo '# changed' >> ~/l2-lab/copy.app/Contents/Resources/pershunt/pershunt.py
```

```
codesign -d -r- ~/l2-lab/copy.app
```

```
codesign --verify --strict ~/l2-lab/copy.app
```

Question 2: did the requirement change? Did the verify notice?

Question 3: if Full Disk Access is granted to that requirement, what could the
altered copy do?

Clean up:

```
mv ~/l2-lab ~/.Trash/
```

## Paste back
The output of Part 3 and your three answers. From Part 1, just say whether each
database was read or skipped.

## What we found (2026-12-12)

The identity of an edited copy does not change, so it would be given the same
access. A security review of the first version of the fix then found more ways in:

| Way in | Why it worked | Fix |
|---|---|---|
| `/usr/bin/python3` | A shim that reads which program to run from a cache you can edit | Run the Command Line Tools Python directly |
| Library injection | `DYLD_INSERT_LIBRARIES` loads code into an app without the hardened runtime | Sign with `--options runtime`; refuse without it |
| A copy swapped for a symlink mid-check | The check looked at one path, the script ran from another | Check and run from one fixed, root-owned path |
| The startup scan | It had no guard, so a copy could run its own script | Both scans go through one guarded runner |
| `CFFIXED_USER_HOME` | Redirects the home folder to fake, clean files | Take the home folder from the account database |
| Editing `build/` during the `sudo` prompt | The installer accepted any valid signature | Compare the installed `cdhash` with the one built |

What this does not cover: your source folders are yours to write, so a program
running as you could change the code **before** you build it. Read `git status`
and `git diff` before an install.

## Part 4: Install and run an audit

Check nothing has changed that you did not expect:

```
cd ~/Projects/menu-bar-security
```

```
git status
```

```
scripts/make-app.sh --install
```

From the shield menu, choose **Scan Privacy Permissions…**. With Full Disk Access
off it should say `INCOMPLETE`.

Then click **Open Full Disk Access Settings**, press `+`, press `Cmd-Shift-G`,
enter `/Applications/Utilities`, and add the app. Quit it from the shield menu,
open it again and rescan.

When you have finished, switch Full Disk Access **off** again.

**Real run, 2026-12-12:** installed to `/Applications/Utilities`. Without Full Disk
Access the privacy scan said `INCOMPLETE`; with it, both databases were read
through the app. Full Disk Access switched off again.
