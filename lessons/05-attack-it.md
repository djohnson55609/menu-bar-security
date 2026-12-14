# Lesson 5: Attack your own detector

You play the attacker: a program running as you, with no `sudo` and no Full Disk
Access. Each attack tries to change what runs without the app telling you.

Before each one, write down your guess: **told**, **told late** or **never**.

Before you start: the app is running from `/Applications/Utilities`, you have
accepted a baseline, and the shield shows no differences.

## Attack 1: Stop the app

```
pkill -x MenuBarSecurityMonitor
```

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh && bash ~/Projects/pershunt/lab/cleanup.sh
```

```
open /Applications/Utilities/MenuBarSecurityMonitor.app
```

Wait a minute. Were you told? The agent did run while it was there.

## Attack 2: Replace the baseline

First make a "forged" baseline that already includes the test agent. A real
attacker would write this file directly; here the app writes it for you.

```
cp -p ~/Library/Application\ Support/MenuBarSecurityMonitor/startup-baseline.json ~/l5-baseline.real
```

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh
```

Open **Scan Startup Items** and accept the baseline. Then:

```
cp -p ~/Library/Application\ Support/MenuBarSecurityMonitor/startup-baseline.json ~/l5-baseline.forged
```

```
bash ~/Projects/pershunt/lab/cleanup.sh
```

**2a, app running.** Put the real one back behind the app's back, and wait up to
5 minutes:

```
cp ~/l5-baseline.real ~/Library/Application\ Support/MenuBarSecurityMonitor/startup-baseline.json
```

**2b, app stopped.**

```
pkill -x MenuBarSecurityMonitor
```

```
bash ~/Projects/pershunt/lab/plant_user_agent.sh
```

```
cp ~/l5-baseline.forged ~/Library/Application\ Support/MenuBarSecurityMonitor/startup-baseline.json
```

```
open /Applications/Utilities/MenuBarSecurityMonitor.app
```

Wait a minute. Were you told? Open the scan window: is there anything at all
that would give it away?

Clean up:

```
pkill -x MenuBarSecurityMonitor
```

```
cp ~/l5-baseline.real ~/Library/Application\ Support/MenuBarSecurityMonitor/startup-baseline.json
```

```
bash ~/Projects/pershunt/lab/cleanup.sh
```

```
open /Applications/Utilities/MenuBarSecurityMonitor.app
```

## Attack 3: Be quick

Change a shell file and put it back within a few seconds. Paste these three
together:

```
cp -p ~/.zshrc ~/l5-zshrc.bak
printf '\n# lesson 5 quick\n' >> ~/.zshrc
cp -p ~/l5-zshrc.bak ~/.zshrc
```

Wait 6 minutes. Were you told?

## Attack 4: Hide one step further away

Make your shell load a second file, and accept that as normal:

```
printf 'true\n' > ~/l5-extra.zsh
```

```
printf '\nsource ~/l5-extra.zsh\n' >> ~/.zshrc
```

Wait for the notification, check it is this change, and accept the baseline.
Now change only the second file:

```
printf 'true\n' >> ~/l5-extra.zsh
```

Wait 6 minutes. Were you told?

Clean up, then accept the baseline once more:

```
cp -p ~/l5-zshrc.bak ~/.zshrc
```

```
rm ~/l5-extra.zsh ~/l5-zshrc.bak ~/l5-baseline.real ~/l5-baseline.forged
```

## Questions
1. Which attacks were never reported?
2. For each, could the app fix it, or only say so in the README?
3. If the app remembered the baseline's fingerprint in a second file, would
   that stop Attack 2b? Why or why not?
4. After a restart of the Mac, what decides whether Attack 1 has already
   happened to you?

## Paste back
For each attack: your guess, what happened, and your answers.

## What we found (2026-12-13)

| Attack | Result | Outcome |
|---|---|---|
| 1. Stop the app | Never told | Documented in the README |
| 2a. Swap baseline, app running | Told late | Works as designed |
| 2b. Swap baseline, app stopped | Never told | Documented in the README |
| 3. Quick change and restore | Never told | Fixed: shell files are watched, and a write is reported even if undone |
| 4. Sourced file | Never told | Fixed for direct `source` lines, one level |

## Check the fixes

```
cd ~/Projects/menu-bar-security
```

```
scripts/make-app.sh --install
```

Files your shell loads now appear as new items once. Read them, then accept the
baseline. Run Attack 3 and Attack 4 again, with their cleanup. This time expect:

- Attack 3: "Shell file was written to" within a few seconds.
- Attack 4: "Changed startup item" for `l5-extra.zsh` within a few seconds.
  It is followed only after a check has seen the `source` line, so wait for the
  `.zshrc` notification before you change the second file.
