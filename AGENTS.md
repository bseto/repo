# Using this repo

For an agent (or a person) setting up R.E.P.O. on someone's Mac, or keeping it working. "repo" here
is the game R.E.P.O., Steam app 3241660. `setup.sh` does the work; do not redo its steps by hand.

## Run it

```sh
./setup.sh check      # what is and isn't set up; changes nothing; exit 1 if something is missing
./setup.sh            # do everything that is missing
```

| Exit code | Meaning |
|---|---|
| 0 | Done |
| 1 | Error, printed after `ERROR:` |
| 2 | Unknown option |
| 10 | A person has to do something, printed after `ACTION NEEDED:` |

Without a terminal, the script cannot wait for a person, so it exits 10. Pass the message on, wait
until they say it is done, then run the same command again. It skips what is finished.

Leave these to the person: signing in to Steam (password and Steam Guard), the macOS permission,
and the Install and Play buttons if you cannot control the screen.

**Setup closes Steam, and the last step starts the game.** Ask first if they may be using either.
`--no-launch` skips the start. The script will not change mods while the game runs.

## What it does

1. Checks for Apple silicon and macOS 27.
2. Checks that Steam is in `/Applications` and signed in.
3. Downloads the latest Hadron from GitHub, checks its checksum, developer signature and Apple
   notarization, and installs it. Saves a copy of Valve's Steam.app, then runs `hadron setup`.
4. Has the person install the game and start it once, which creates its Windows folder (prefix).
5. Sets `winhttp=native,builtin` for `REPO.exe` in the prefix's registry, so that BepInEx loads.
6. Downloads the mods in `mods/packages.lock.json` from Thunderstore, checks each against its
   SHA-256, backs up the current mods and copies the new ones in.
7. Starts the game and checks BepInEx's log for every mod.

**No Steam launch options are needed.** Do not set `WINEDLLOVERRIDES` there: it replaces the
overrides Hadron itself needs.

## Mods

`--no-potions` leaves out Unique Potions and REPO Alchemy, `--vanilla-prices` leaves out
NoShopInflation. Everyone in a lobby should make the same choice.

Settings files that already exist are kept. `--reset-settings` puts the pack's back.

**New pack from the friend who makes `REPO_Mod_Installer.exe`:** never run the .exe. Read the list
out of it, review, and install:

```sh
tools/import-installer.py ~/Downloads/REPO_Mod_Installer.exe   # needs python3
git diff mods
./setup.sh mods
```

Mods are not updated on their own; the versions are the ones in the lock file. A mod someone adds to
`BepInEx/plugins` themselves is left alone.

## Troubleshooting

| Problem | Do this |
|---|---|
| "macOS blocked the change to Steam" | System Settings, Privacy & Security, App Management: allow the app the script runs in (Terminal, or the agent's app) and Hadron. Run it again. |
| R.E.P.O. lost its Install or Play button, or stopped starting after a Steam update | `/Applications/Hadron.app/Contents/MacOS/Hadron repair` (closes Steam). If it says Hadron needs an update, use `update` in place of `repair`. |
| Steam says cloud sync failed, often after the Mac slept | Do not choose to play anyway. Restart Steam, wait until it is signed in, press Play. |
| Mods do not load | `./setup.sh check`, then read `BepInEx/LogOutput.log` in the game folder. No log at all means the winhttp override or `winhttp.dll` is missing: `./setup.sh mods`. |
| The game breaks with mods | Try `./setup.sh remove-mods`, then `./setup.sh mods --no-potions`. The pack's author marks the potions as unverified on the current game version. |
| Friends cannot hear them | Allow the microphone under Privacy & Security, Microphone, and restart the game. |
| Extra text window beside the game | That is BepInEx's console. In `BepInEx/config/BepInEx.cfg`, set `Enabled = false` under `[Logging.Console]`. |

Where things are:

- Game: `~/Library/Application Support/Steam/steamapps/common/REPO` (or another Steam library)
- Prefix, with saves: `steamapps/compatdata/3241660/pfx`, in the same library. Do not delete it.
- Hadron's logs: `~/Library/Logs/Hadron/3241660-*.log`
- Backups and downloads: `~/Library/Application Support/repo-mac`

## Undo

1. `./setup.sh remove-mods` moves the mods into a backup.
2. `/Applications/Hadron.app/Contents/MacOS/Hadron uninstall` takes Hadron out of Steam.
3. Reinstall Steam from Valve to get its original signature back, and move Hadron to the Trash.

## What has been tested

- On an M6 MacBook with macOS 27.3.1: Hadron 0.4.2 with the game and all 13 mods, and `check`.
- On copies in a scratch folder: installing, updating and removing mods, a tampered download, a game
  on another drive, the importer, and Hadron's download and signature checks.
- **Not yet tested:** the whole script on a Mac that has never had Hadron, including the App
  Management step.

## Changing the script

It runs on what macOS ships: bash 3.2, `/usr/bin/jq`, no Homebrew or Python. Point `STEAM_DIR`,
`STATE_DIR` and `APPS_DIR` at copies to test. `hadron setup` and `repair` always act on the real
`/Applications/Steam.app`, whatever those say. Do not commit mod files or the installer .exe.
