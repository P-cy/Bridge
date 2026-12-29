<p align="center">
  <img src="Tools/bridge-icon.svg" alt="Bridge" width="112" height="112" />
</p>

<h1 align="center">Bridge</h1>

<p align="center">
  Run Windows games from Steam, Epic Games, or standalone <code>.exe</code> files on Apple Silicon Macs.
</p>

<p align="center">
  <a href="https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.dmg">
    <img src="https://img.shields.io/badge/Download_Bridge.dmg-v0.1.0-0071E3?style=for-the-badge&logo=apple&logoColor=white" alt="Download Bridge.dmg for macOS" />
  </a>
  <br />
  <sub>macOS blocks the first start. Click <b>Done</b>, then <b>System Settings &gt; Privacy &amp; Security &gt; Open Anyway</b>. <a href="#install">Why?</a></sub>
</p>

<p align="center">
  <a href="https://github.com/P-cy/Bridge/releases/latest"><img src="https://img.shields.io/github/v/release/P-cy/Bridge?label=Release&color=0071E3" alt="Latest Release" /></a>
  <a href="https://github.com/P-cy/Bridge/actions/workflows/ci.yml"><img src="https://github.com/P-cy/Bridge/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-000000?logo=apple" alt="macOS 15 or later" />
  <img src="https://img.shields.io/badge/Apple_Silicon-M1%20%7C%20M2%20%7C%20M3%20%7C%20M4%20%7C%20M5-24292F" alt="Apple Silicon" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPLv3" /></a>
</p>

<p align="center">
  <strong>English</strong> · <a href="docs/README.th.md">ภาษาไทย</a> · <a href="https://github.com/P-cy/Bridge/releases">Releases</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

<p align="center">
  <img src="docs/images/bridge.gif" alt="Choosing a game in Bridge and opening its picture settings" width="880" />
  <br />
  <sub>The real app, with made-up sample games.</sub>
</p>

---

Bridge is a native macOS app (`Bridge.app`) and CLI (`bridge`) for playing Windows games on Apple Silicon Macs using Wine 11, DXMT, and Apple's D3DMetal. Its Wine is built from the source code that [CodeWeavers](https://www.codeweavers.com) publishes for [CrossOver](https://www.codeweavers.com/crossover).

When you click **Play**, Bridge starts the game, waits for it to launch, and then quits, leaving only a small helper that closes Steam after your game. Steam runs without its store and library windows, its web pages get background priority while you play, and it closes by itself once Steam Cloud has had time to sync.

> [!NOTE]
> **This is an early release (`v0.1.0`).** Many games have not been tried yet, and some will not work. When something breaks, press **Copy Report** in the gear menu and paste it into an issue.

## Requirements

- Apple Silicon Mac (M1, M2, M3, M4, or M5)
- macOS 15 or later. DirectX 12 games need macOS 26, because setup installs D3DMetal only there. macOS 15 runs DirectX 10 and 11 games.
- About 5 GB of free disk space, plus your games
- Rosetta 2 (Bridge offers a one-click button to install it on first launch)
- 16 GB unified memory recommended for DirectX 12 and Unreal Engine 5 games. With 8 GB, large games may stutter badly or not start.

## Install

### Option 1: Download the `.dmg` (recommended)

1. Download **[Bridge-macOS.dmg](https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.dmg)** from [GitHub Releases](https://github.com/P-cy/Bridge/releases/latest).
2. Open it and drag **Bridge** into **Applications**.
3. Open Bridge. macOS says it cannot verify the app. Click **Done**.
4. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to Bridge. You only do this once.

macOS does this because Bridge is not notarized, which requires a paid Apple developer account. The source is all here, and every release lists its SHA-256 checksums. If macOS says the app is *damaged* instead, run this in Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Bridge.app
```

> Prefer a `.zip` archive with a local `install.sh` script? Download **[Bridge-macOS.zip](https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.zip)**, unzip it, and run `sh install.sh`.

### Option 2: One-line install

Open **Terminal** and run:

```sh
curl -fsSL https://raw.githubusercontent.com/P-cy/Bridge/main/install.sh | sh
```

It downloads the latest release, installs Rosetta 2 if it is missing, puts `Bridge.app` in `/Applications`, adds the `bridge` command and opens Bridge. It also removes the macOS download flag, so there is no "Open Anyway" step. [Read the script](install.sh) before you run it if you like.

### Option 3: Build from source

Requires Xcode or Swift 5.9+:

```sh
git clone https://github.com/P-cy/Bridge.git
cd Bridge
./Tools/install-desktop-app.sh
```

## First Launch

1. Open **Bridge.app** and click **Set Up Steam** (or run `bridge setup` in Terminal).
   Bridge downloads about 350 MB: Wine, the graphics layer and Steam. It takes a few minutes, depending on your internet.
2. Click **Open Steam**. The first time, Steam updates itself (about 256 MB) before its sign-in window appears. Sign in and install a Windows game.
3. Click **Close Steam** inside Bridge when downloads finish. Your installed games appear along the bottom of the window.
4. Pick a game and click **Play**. Click **Picture** first if you want to change its graphics. Bridge closes itself once the game is running. If the game crashes, open Bridge again, click the gear and choose **Copy Report**.

The first time you play, macOS may ask about the microphone and devices on your network. Both come from Steam and some games. You can choose **Don't Allow** and still play online.

<p align="center">
  <img src="docs/images/picture-panel.png" alt="The Picture panel with quality levels, fine-tuning and frame rate switches" width="720" />
</p>

If a game has an update, click **Open Steam**, let it download, then click **Close Steam** before you play.

After setup, the **+** tile next to your games adds Windows `.exe` games that are not on Steam. Open the gear menu (**Options**) to switch between English and Thai, force quit a stuck game, or open logs.

## Is It Safe, and How Do I Remove It?

- **Your Steam password:** you sign in inside Valve's own Windows Steam program. Bridge never asks for your password.
- **The app is not signed with a paid Apple certificate**, which is why macOS blocks it the first time. The source is all here, and you can build it yourself (Option 3).
- **What Bridge changes:** its files, Steam and your games go in `~/Library/Application Support/Bridge`. Outside it there are only small macOS settings and cache files named `io.github.p-cy.bridge`. Inside that folder it replaces one Steam helper file so that Steam's windows draw correctly ([source](Tools/webhelper-wrapper/webhelper_wrapper.c)).
- **To remove one game:** click **Open Steam** and uninstall it there.
- **To uninstall everything:** close Steam in Bridge, move Bridge from Applications to the Trash, then delete `~/Library/Application Support/Bridge`. **This also deletes the games installed there and any saves that are not in Steam Cloud.** If you used the one-line install, also delete the `bridge` link it created in `/usr/local/bin`, `/opt/homebrew/bin` or `~/.local/bin`.

## What Bridge Does Automatically

- **Gets out of the way:** Quits once the game has started, and gives `steamwebhelper` and `EpicWebHelper` background priority (`taskpolicy -b`).
- **Checks a game before starting it:** Scans installed Windows games (even without a recipe) to detect DirectX 11/12, Unreal or Unity engines, DLSS DLLs, missing Visual C++ runtimes (`vcrun2022` / `vcrun2022_x86`), and kernel anti-cheat files.
- **Steam, Epic, and standalone `.exe` support:** Reads Steam libraries (including external drives via `libraryfolders.vdf`), Epic Games via `legendary`, and custom `.exe` paths. Epic needs Terminal and Python 3.10 or newer: `bridge epic setup`, `bridge epic login`, `bridge epic list`, then `bridge epic install`.
- **Anti-cheat warnings:** Flags games that rely on kernel anti-cheat incompatible with Wine on macOS before you launch them.
- **Graphics that really change the game:** **Picture** edits the game's own options. Unreal Engine games get textures, shadows, lighting and more, each on its own. Other games show only the switches that work for them.
- **Mouse stays in the game:** Bridge can pause macOS hot corners while you play and put them back afterwards.
- **Keeps your settings:** Switching graphics presets changes only the options the preset owns. Everything you set in the game stays.
- **Diagnostics and benchmarking:** Includes `bridge doctor --deep`, privacy-redacted bug reports (**Copy Report** / `bridge report --copy`), bottle snapshots (`bridge snapshot`), and read-only Metal HUD benchmarking (`bridge bench`).
- **Bilingual UI:** Supports English and Thai, selectable inside **Options** or automatically from macOS system language.

## Game Compatibility

Bridge is not made for one particular game. It looks at each game's files and picks settings for it, so games that are not listed here can work too. How well a game runs is unknown until someone tries it, and reports are very welcome.

> [!NOTE]
> Online multiplayer games with kernel-level anti-cheat (Valorant, Apex Legends, Fortnite, Destiny 2, PUBG, Rainbow Six Siege, Call of Duty, GTA Online, and Elden Ring online mode) cannot run under Wine on macOS.

### Played so far

| Game | AppID | Backend | Notes |
|---|---:|---|---|
| **Palworld** | `1623730` | D3DMetal + MetalFX | `-dx12`; includes 3 graphics presets and VSync toggle |
| **Skyrim Special Edition** | `489830` | D3DMetal | Includes startup crash fix and 3 graphics presets; starts full screen at your screen size |

**Skyrim on a MacBook Air:** about 60 FPS on Medium. After a few minutes the Mac gets warm and drops to between 50 and 57 FPS. We have played only the opening so far.

**Palworld on a 16 GB Mac:** it starts at about 7 to 9 GB and grew to about 15 GB after two hours in our sessions, then stuttered, and once it froze. Bridge now makes the game keep less graphics memory in reserve, which saved about half a gigabyte in a short test. Working memory for effects is also asked for in smaller pieces, which has not been tested in the game yet. The graphics layer does not give memory back after a heavy fight, so still save and restart about every 45 minutes. Bridge shows a message when memory runs low. The game sometimes crashed in the first seconds after starting. The engine now has a fix for the cause we found, but if it still happens, start the game again and send a report.

<details>
<summary>Settings included for 13 more games, not tested yet</summary>

These recipes set launch options and choose a graphics mode based on what each game uses. They are starting points, not proof that a game runs.

| Game | AppID | Recommended Backend | Notes |
|---|---:|---|---|
| Black Myth: Wukong | `2358720` | D3DMetal + MetalFX | UE5 DX12; enable DLSS upscaling on 16 GB Macs |
| Cyberpunk 2077 | `1091500` | D3DMetal + MetalFX | Passes `--launcher-skip` |
| DARK SOULS III | `374320` | DXMT | DirectX 11 |
| ELDEN RING | `1245620` | D3DMetal | Offline only; Easy Anti-Cheat blocks online play |
| God of War | `1593500` | DXMT + MetalFX | DirectX 11 with DLSS-to-MetalFX |
| Grand Theft Auto V | `271590` | DXMT | Story Mode via `-nobattleye`; GTA Online is blocked by BattlEye |
| Hogwarts Legacy | `990080` | D3DMetal + MetalFX | 16 GB+ unified memory recommended |
| Lethal Company | `1966720` | DXMT | DirectX 11 |
| Marvel's Spider-Man Remastered | `1817070` | D3DMetal + MetalFX | Disable Ray Tracing on 16 GB Macs |
| Red Dead Redemption 2 | `1174180` | D3DMetal + MetalFX | Select DirectX 12 in-game |
| Resident Evil 4 | `2050650` | D3DMetal | Enable AMD FSR 2; keep texture budget within 2–3 GB on 16 GB Macs |
| Sekiro: Shadows Die Twice | `814380` | DXMT | DirectX 11 |
| The Witcher 3: Wild Hunt | `292030` | DXMT | Passes `--launcher-skip`; DirectX 11 |

</details>

## CLI Commands

```sh
# Automated first-run setup (downloads Wine 11, creates the bottle, installs Steam)
bridge setup

# Inspect any installed game or Windows .exe (API, engine, DLSS, runtimes, anti-cheat)
bridge inspect steam 1623730
bridge inspect /path/to/Game.exe

# Launch a Steam game directly (silent Steam, runtime checks, auto-quit on exit)
bridge play steam palworld
bridge play steam 1091500

# Add and launch a standalone Windows executable
bridge custom add steam /path/to/Game.exe --name "Example Game"
bridge custom play "Example Game"

# Install Windows Visual C++ runtimes
bridge runtime list steam
bridge runtime install steam vcrun2022

# Diagnostics and privacy-redacted bug reports
bridge doctor --deep --bottle steam
bridge report steam --copy

# Graphics, upscaling, snapshots, and benchmarking
bridge graphics set steam d3dmetal            # d3dmetal, dxmt, dxvk, wined3d
bridge play steam palworld --no-auto-backend  # Keep the mode you set instead of the one Bridge picks
bridge metalfx steam on --lod-bias=-0.5       # DLSS-to-MetalFX with sharpness bias
bridge hud steam on                           # Toggle Apple Metal performance HUD
bridge snapshot save steam golden             # Back up bottle config and game .ini files
bridge bench setup steam on                   # Enable Metal HUD frame logging
bridge bench run steam --exe Palworld-Win64-Shipping.exe --minutes 10
```

All runtime data is stored under `~/Library/Application Support/Bridge/` (`Bottles/`, `Engines/`, `Recipes/`, `Tools/`).

## Adding a Game Recipe

Drop a `.json` file into `~/Library/Application Support/Bridge/Recipes/` to test locally, or open a pull request adding it to [`Sources/BridgeCore/Resources/recipes/`](Sources/BridgeCore/Resources/recipes/). See [CONTRIBUTING.md](CONTRIBUTING.md) for the schema and testing steps.

## Documentation

- [Thai Documentation (ภาษาไทย)](docs/README.th.md)
- [Engine and Graphics Architecture](docs/architecture.md)
- [Direct Scanout, Frame Pacing and ARM64 Notes](docs/direct-scanout.md)
- [Building Custom Wine Engines](docs/building-the-engine.md)
- [MKSS Per-Game Tuning](docs/mkss.md)
- [Skyrim SE Crash Analysis](docs/skyrim-d3dmetal.md)
- [Third-Party Licenses](THIRD_PARTY_LICENSES.md) · [Changelog](CHANGELOG.md) · [Security Policy](SECURITY.md)

## Support Wine

Bridge exists because of other people's work, most of all [CodeWeavers](https://www.codeweavers.com). They are a major contributor to Wine, they do much of the work that makes it run on a Mac, and they pay for it by selling [CrossOver](https://www.codeweavers.com/crossover).

**If you can afford CrossOver, please buy it.** It has a free trial, real customer support, and far more tested games than Bridge. Bridge is a free hobby project. It does not include the CrossOver app, sells nothing, and has no ads or affiliate links.

Thanks also to:

- [Wine](https://www.winehq.org) and everyone who contributes to it ([donate](https://www.winehq.org/donate))
- [DXMT](https://github.com/3Shain/dxmt) by 3Shain, which runs DirectX 10 and 11 on Metal
- [Gcenx](https://github.com/Gcenx), who packages the Game Porting Toolkit

Problems in Bridge belong in [Bridge's issues](https://github.com/P-cy/Bridge/issues). Please do not send them to CodeWeavers or Wine.

## License

Bridge is licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

Bridge does not contain Apple's D3DMetal or Game Porting Toolkit. On macOS 26, setup downloads [Gcenx's repackaged copy](https://github.com/Gcenx/game-porting-toolkit) of the toolkit to your Mac, where Apple's license terms apply to you. If you do not want that, set up with `bridge setup --graphics dxmt` in Terminal instead. DirectX 12 games will not run then.

Bridge is an independent project. It is not affiliated with or endorsed by Apple, Valve, Epic Games, Microsoft or CodeWeavers.
