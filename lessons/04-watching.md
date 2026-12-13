# Lesson 4: Noticing a change as it happens

The app will watch the launch folders instead of waiting for you to press Scan.
What it watches decides what it misses, so look at what actually changes.

Run these in Terminal. No `sudo` or Full Disk Access needed.

## Part 1: A new file

Note when the folder and nothing else was last changed:

```
stat -f '%Sm %N' -t '%H:%M:%S' ~/Library/LaunchAgents
```

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh
```

```
stat -f '%Sm %N' -t '%H:%M:%S' ~/Library/LaunchAgents ~/Library/LaunchAgents/com.pershunt.lab.hello.plist
```

## Part 2: An edit to a file that is already there

Wait a few seconds, then add an empty line to the plist:

```
printf '\n' >> ~/Library/LaunchAgents/com.pershunt.lab.hello.plist
```

```
stat -f '%Sm %N' -t '%H:%M:%S' ~/Library/LaunchAgents ~/Library/LaunchAgents/com.pershunt.lab.hello.plist
```

## Part 3: Clean up

```
bash ~/Projects/pershunt/lab/cleanup.sh
```

## Questions
1. In Part 2, which time changed: the folder's, the file's or both?
2. What would a watcher that only notices changes to the folder's list of files miss?
3. An accepted agent runs `~/x.sh`, and malware rewrites `x.sh`. Would watching the three launch folders notice? What in the app would, and when?

## Paste back
The three `stat` outputs and your answers.

## What we found (2026-12-12)
- Editing a file changes the file's time, not the folder's. The app watches file by file (FSEvents with file events), not just folder listings.
- A rewritten script outside the launch folders raises no event. A full scan every 5 minutes covers that, shell files and cron.
- FSEvents missed file edits when the watched path went through a symlink and did not exist yet. The watcher resolves real paths first.
- The app also alerts if the baseline file changes without you accepting. It only remembers this while it is running.

## Part 4: Live, in the app

```
cd ~/Projects/menu-bar-security
```

```
scripts/make-app.sh --install
```

Allow notifications if asked. Then plant the test agent and wait, without opening any window:

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh
```

You should get a notification within a few seconds and a warning on the shield.

```
bash ~/Projects/pershunt/lab/cleanup.sh
```

Now a change no folder shows. Allow up to 5 minutes:

```
cp -p ~/.zshrc ~/l4-zshrc.bak
```

```
printf '\n# lesson 4 test\n' >> ~/.zshrc
```

After the notification, restore it:

```
mv ~/l4-zshrc.bak ~/.zshrc
```

## What the review found, and the fixes
- One huge (sparse) file named in a plist stalled the startup check, so nothing new was reported. pershunt now reads only up to a size limit, and a FIFO or oversized file is reported instead of waited on.
- A plist planted and removed between checks left no trace. The app now uses the file names from the folder events and reports one that vanished.
- Saving a baseline re-read the file, so a swapped file could be adopted. The fingerprint now comes from the bytes written.
- No baseline looked calm. The shield now warns until you accept one.
- A long name could push the command out of a notification. Names are cut short and the file and folder always show.
- A launch folder turned into a link is now re-watched and reported.
- Checks are at least 10 seconds apart.

Still possible: an attacker who stops the app, or swaps a file already in your baseline and puts it back between checks.

## Part 5: Plant and remove

```
cd ~/Projects/menu-bar-security
```

```
scripts/make-app.sh --install
```

Quit the running app from the shield menu and open it again from `/Applications/Utilities`. Wait a minute, then:

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh && bash ~/Projects/pershunt/lab/cleanup.sh
```

You should be told that a launch file appeared, then vanished.
