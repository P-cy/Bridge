# Changelog

All notable changes to Bridge are documented in this file.

## [0.1.0] - 2026-12-29

First early public release of Bridge for Apple Silicon Macs.

### Added
- Native macOS launcher (`Bridge.app`) that fills the window with the chosen game's artwork, with one **Play** button and the other games along the bottom. English and Thai.
- **Picture** panel that edits the game's own graphics options: each Unreal Engine quality group, VSync, MetalFX and the frame rate display. It shows only what works for the chosen game.
- Graphics mode chosen for each game when you press **Play**. There is nothing to pick.
- Three graphics presets for Skyrim, and first settings that fill the screen on a new install.
- Optional pause of macOS hot corners while a game runs, restored afterwards even if Bridge or the Mac stopped in between.
- `memory.log` in the bottle's log folder: the game's memory, what it is made of, and macOS swap every 30 seconds. Earlier sessions stay in the file.
- A message over the game when it has grown to three quarters of the Mac's memory, so there is time to save and restart.
- Palworld keeps less graphics memory in reserve: about half a gigabyte less in a short test. It also asks for effect memory in smaller pieces; this part is not yet tested in the game.
- Wine engine fix for a crash when a thread runs into code that an overlay is changing at that moment, a cause of games closing right after they start.
- New bottles have their own Documents, Desktop and similar folders instead of links to the Mac's, so Steam no longer makes macOS ask for access to them.
- Cleanup of game programs left running after their Wine server was killed, and a log that no longer grows without end when that happens.
- Game launch that gets out of the way: waits for the game process to start (showing errors if launch fails), then quits `Bridge.app`, runs Steam silently, throttles `steamwebhelper` / `EpicWebHelper` to background QoS during play, and shuts down Steam cleanly after exit so Steam Cloud finishes syncing.
- Automated first-run setup (`bridge setup` and **Set Up Steam**) with Rosetta 2 gating, a prebuilt Wine 11 engine that runs DirectX 12 through D3DMetal on macOS 26, graphics configuration, and Steam installation.
- Interactive Steam session banner with live library polling and a **Close Steam** button for clean shutdown.
- Automatic pre-launch game inspection (`bridge inspect`) detecting DirectX 11/12, Unreal/Unity engines, DLSS DLLs, missing Visual C++ runtimes (`vcrun2022`, `vcrun2022_x86`), and on-disk kernel anti-cheat files.
- JSON game recipes for 15 games, two of them tested, (`Sources/BridgeCore/Resources/recipes/*.json`) with local overrides under `~/Library/Application Support/Bridge/Recipes/`, plus `anticheat.json` warnings and launch confirmations.
- Unified library supporting Steam (including external libraries via `libraryfolders.vdf`), Epic Games (via `legendary`), and standalone Windows `.exe` files.
- A message the next time Bridge opens if the last game closed right after it started, and a **Report a Problem on GitHub** link in Options.
- Privacy-redacted diagnostics reports (`bridge report --copy` and **Copy Report**), system and thermal checks (`bridge doctor --deep`), bottle snapshots (`bridge snapshot`), and read-only Metal HUD benchmarking (`bridge bench`).
- Disk image with its own look: drag Bridge across the bridge to Applications, with the steps for the first start in the window.
- Direct `.dmg` disk image, `.zip` archive, one-line `install.sh` script, GitHub Actions CI/Release workflows, and GNU GPLv3 licensing with `THIRD_PARTY_LICENSES.md`.
