# Changelog

Versions 0.1.0 to 0.3.0 were not kept when they were replaced. Their commits here were rebuilt from the changes made in each version, so they may differ in small details from the files that were installed at the time.

## 0.7.3 (2026-12-08)

- Checked against Azeroth Survivors Reborn 0.8.15: every game event and meter field the addon reads is unchanged, so recording works as before.
- No new features or fixes; only the version number changed.

## 0.7.2 (2026-12-02)

- Each damage, healing and critical-strike line keeps the icon the game's own meter shows for it, so the website can show icons for amulets, procs and anything else it has no data for, in any client language.

## 0.7.1 (2026-12-02)

- Jewelry cards keep the stats they change, so an upgraded ring shows "Radius 67 → 91" on the website.
- A ring's or amulet's upgrade keeps its stats from before as well.
- The website now shows each spell card's bonus with the spell's total before and after, such as "+12% damage (30% → 42%)".

## 0.7.0 (2026-12-02)

- Records every hand of cards: each level-up's spells and each chest's jewelry, with every card's rarity, rank and bonuses, and what you did with the hand (picked, rerolled, skipped, banished a card, or put it away).
- Each ability upgrade now keeps the card it came from: its rarity and bonuses, such as +20% damage or +15% area. The website shows every upgrade of each ability (all your Consecration picks, for example), what they add up to, and how often top players take each card.
- Nothing to set up; it works on your next run. Runs from older versions have no card details.

## 0.6.0 (2026-12-01)

- New settings window. `/asrlogs` opens it, as does a button under Interface → AddOns → ASR Logs. It has:
  - what the addon does and the website address to copy
  - whether a run is recording and how many runs are stored
  - the auto-save checkbox
  - a 1-30 slider for how many runs to keep
  - the stored runs (newest first, with a Copy button each)
  - Export latest, Save now and Clear all (with a confirmation)
- The keep slider never deletes runs by itself. Below the number stored, it warns that the oldest go when your next run is stored. `/asrlogs keep <n>` still trims at once.
- `/asrlogs help` prints the status and commands (what `/asrlogs` printed before).
- Text that the game's font could draw as boxes (ellipsis, long dash) now uses plain characters.

## 0.5.2 (2026-12-01)

- Keeps the newest 10 runs instead of 60, so logins and reloads stay quick. The game reads and writes the whole saved file each time, and 60 long runs could reach about 6 MB.
- `/asrlogs keep <1-30>` sets the limit. Lowering it trims straight away; `/asrlogs keep` shows the setting.
- A dropped run is named in chat and on screen.
- Upgrading with more runs than the limit: nothing is dropped at load. A warning shows once, and the oldest are dropped only when your next run is stored, so there is time to upload them first.
- A run saved at logout never drops another; the list is trimmed at the next run.

## 0.5.1 (2026-12-01)

- The addon says what it does and where runs go. A welcome in chat the first time it loads, `/asrlogs`, and the end-of-run message all name the website, asr-logs.azreborn.workers.dev.
- The export window shows the website address in a box you can copy (links can't be clicked in game).
- The addon list's description names the website; the .toc gains `Author`, `X-Website` and `X-Source`.

## 0.5.0 (2026-12-01)

- `/asrlogs auto on`: optional auto-save, off unless you turn it on. After a finished run, once you are back in the hub, the UI reloads once so the game writes your runs and the ASR Logs Uploader sends them. Never during a run, on its end screen or in combat. `/asrlogs auto off` stops it.
- The hub has no chat, so a notice at the top of the screen counts down six seconds before the reload, with a Cancel button. Turning auto-save on or off is also confirmed on screen.
- `/asrlogs` shows whether auto-save is on.

## 0.4.0 (2026-12-01)

- Records health, health max, shield and total damage taken every 5 seconds.
- Records damage taken by source and each spell's biggest critical strike.
- Records your stats (damage, crit, crit damage, cooldown reduction, area, reduction, regen, speed and more) each time one changes.
- The export window includes the new timeline fields.

## 0.3.0 (2026-12-01)

- Tracks picks and upgrades with their time: new abilities and rank-ups, jewelry and amulet ranks, armor and weapons (stars, item level).
- Keeps the jewelry and armor worn even when the end screen clears them.
- Records armor and weapons.
- Raises the event limit to 500.

## 0.2.0 (2026-12-01)

- `/asrlogs export`: a window with the run as text to copy and paste on the website, with Older/Newer buttons for earlier runs. No reload needed.
- The end-of-run chat message points to `/asrlogs export`.

## 0.1.1 (2026-11-30)

- Fragments are no longer stored: an unfinished run under 30 seconds, or one without a zone (a reload, a run left at once).
- Waits for the zone before recording, so a reload no longer starts a run under a stand-in id.
- Records bosses outside the schedule (rift bosses) from the game's banners.

## 0.1.0 (2026-11-30)

- First version: records zone, difficulty, mode, class and result.
- Records damage and healing by ability, with a timeline every 5 seconds.
- Records boss fights with the boss meter, banners, level-ups and the party meter.
- Records abilities, jewelry, talents and the death recap.
- `/asrlogs`, `/asrlogs save`, `/asrlogs clear`.
