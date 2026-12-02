# ASR Logs

An addon for **Azeroth Survivors Reborn** that records every run you play, for uploading to the ASR Logs website:

### 🌐 [asr-logs.azreborn.workers.dev](https://asr-logs.azreborn.workers.dev)

There you get run reports, damage by ability over time, boss fights, survival and stats, side-by-side run comparisons, popular builds per class, and rankings for whole runs and each boss.

## Install

1. Download `ASRLogs-<version>.zip` from [Releases](../../releases), or the `ASRLogs` folder from this repository.
2. Put the `ASRLogs` folder in `Azeroth Survivors\Interface\AddOns\`. The game is usually at `%LOCALAPPDATA%\Programs\Azeroth Survivors`.
3. Start the game, or type `/reload`, and make sure **ASR Logs** is ticked in the addon list.

## Use

Play a run. When it ends, the addon says so in chat. Then do one of these:

- **Copy and paste:** type `/asrlogs export`. A window opens with the run already selected. Press Ctrl+C, then paste it on the website's Upload page.
- **Upload the saved file:** type `/asrlogs save` (it reloads the UI so the game writes the file), then upload `WTF\Account\<account>\SavedVariables\ASRLogs.lua` on the Upload page, or let the ASR Logs Uploader send it.
- **Automatically:** turn on auto-save with `/asrlogs auto on` and keep the ASR Logs Uploader running. After each finished run, once you're back in the hub, a notice at the top of the screen counts down six seconds (with a Cancel button), then the UI reloads once and the uploader sends the run. It's off unless you turn it on.

Addons can't use the network, so the uploader (a small program on your PC) does the sending.

To delete runs later, make an account on the website (a name and a password, no email) and upload while signed in. For the uploader, put the key from your account page in its `config.json` as `"token"`.

## Settings

Type `/asrlogs`, or open Interface → AddOns → ASR Logs, for the settings window:

- **What it does and where runs go:** the website address in a box you can copy.
- **Status:** whether a run is being recorded, and how many runs are stored.
- **Auto-save:** a checkbox.
- **Runs to keep:** a slider from 1 to 30. It never deletes anything by itself. Below the number stored, it warns that the oldest will be dropped when your next run is stored.
- **Stored runs:** newest first, with zone, result, time and date, and a Copy button for each.
- **Buttons:** Export latest, Save now, and Clear all (asks first).

Commands:

| Command | Does |
|---|---|
| `/asrlogs` | Open or close the settings window |
| `/asrlogs help` | What the addon does, its status, and these commands |
| `/asrlogs export` | Copy window for your latest run (`/asrlogs export 2` for the one before) |
| `/asrlogs save` | Write stored runs to disk now (reloads the UI) |
| `/asrlogs auto on` / `off` | Write finished runs for the uploader by itself, back in the hub |
| `/asrlogs keep <1-30>` | How many runs to keep (10 by default) |
| `/asrlogs clear` | Forget the stored runs (the website keeps what it has) |

## What it records

The addon keeps your newest 10 runs (`/asrlogs keep` changes it, from 1 to 30). The game reads and writes the whole saved file at every login and reload, so fewer runs keep those fast. When a run is dropped, the addon says which one, and anything you uploaded stays on the website.

For each run:
- Zone, difficulty, mode, class, result, time, level, kills, bosses and gold.
- Damage and healing by ability, with a sample every 5 seconds for the DPS timeline.
- Boss fights: when each boss came and fell, and damage by ability during the fight, rift bosses included.
- Every ability, jewelry and armor pick and upgrade, with its time, and the card it came from: rarity and bonuses with the totals before and after (0.7+), and a ring's or amulet's stats before and after (0.7.1+).
- Every hand of cards you were dealt, and whether you picked, rerolled, skipped or banished (0.7+).
- Talents, abilities and ranks, jewelry and armor.
- Health, shield and damage taken over time, damage taken by source, your stats as they change, and your biggest critical strikes.
- The death recap when you fall.

It needs the game's own `AzerothSurvivors` addon (always there) and works with `AzerothSurvivorsAPI` when it is on.

## Versions

See [CHANGELOG.md](CHANGELOG.md). Each version is a tagged commit with a zip under Releases.
