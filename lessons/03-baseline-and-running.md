# Lesson 3: What is new, and what is running

A list of startup items is hard to judge. "This was not here yesterday" is much
easier. Try both ideas by hand before the app does them.

Run these in Terminal. No `sudo` and no Full Disk Access needed. The test agent
is the harmless one from `pershunt` Lesson 1: it writes the date to a log.

## Part 1: Save a baseline

```
cd ~/Projects/pershunt
```

```
python3 pershunt.py --only launchd --save-snapshot ~/l3-baseline.json
```

## Part 2: Plant the test agent and compare

```
bash lab/plant_user_agent.sh
```

```
python3 pershunt.py --only launchd --diff ~/l3-baseline.json
```

## Part 3: Is it running?

```
cat ~/pershunt-lab/proof.log
```

```
launchctl print gui/$(id -u)/com.pershunt.lab.hello | grep -E 'state|runs|pid|last exit'
```

Compare with a system daemon on your Mac:

```
launchctl print system/com.nordvpn.macos.helper | grep -E 'state|runs|pid|last exit'
```

## Part 4: Who can change the baseline?

```
ls -l ~/l3-baseline.json
```

## Part 5: Clean up

```
bash lab/cleanup.sh
```

```
python3 pershunt.py --only launchd --diff ~/l3-baseline.json
```

```
mv ~/l3-baseline.json ~/.Trash/
```

## Questions
1. What did the diff in Part 2 report, and what would have told you it was suspicious?
2. The agent ran, so why does `launchctl` show what it shows? Is "not running" the same as harmless?
3. If malware running as you added an agent and then edited the baseline, what would the app report? How could you notice?

## Paste back
The diff from Part 2, the two `launchctl` results and your three answers.

## What we found (2026-12-12)
- `! runs inline code` was the warning sign. `signature: apple` described `/bin/sh`, not the command.
- "Not running" is not harmless: the agent had already run (`runs = 1`) and finished.
- A baseline you can write, malware running as you can write too. It would then report nothing new. The app shows the baseline's date and fingerprint, and you have to notice a change.

## Part 6: The same, in the app

```
cd ~/Projects/menu-bar-security
```

```
scripts/make-app.sh --install
```

Open **Scan Startup Items…**, check each row, then **Accept as Baseline…**. Write
down the fingerprint. Plant the agent:

```
cd ~/Projects/pershunt
```

```
bash lab/plant_user_agent.sh
```

Press **Scan Again**. Then clean up and scan once more:

```
bash lab/cleanup.sh
```

Note what Status and Running say for the test agent each time.

## Review findings (2026-12-12)
The first version could report "0 new, 0 changed" while things had changed.

- A rewritten script behind an unchanged command showed nothing. Plists, programs and file arguments are now compared by content, and so is the signer.
- Comparing the tidied display text made different commands look equal. Compare raw values; tidy only for display.
- A folder that could not be searched read as empty. Unreadable is not the same as none.
- Only flagged shell lines were listed, so an added `source` line was invisible. Every startup file is now a row.
- A failed `crontab` looked like no jobs.
- "Not loaded" is now said only when `launchctl` reports no such service.

Still not covered: files that a script opens in turn.

**Real run:** the test agent showed as New, then `.zshrc` showed Changed after a comment was added and 0 changed after restoring it.
