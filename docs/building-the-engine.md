# Building Custom Wine Engines

Bridge supports selectable Wine engine lines per bottle (`bridge engine list`). `bridge setup` downloads the `standard` engine, already built. You do not need anything on this page to play games.

| Engine Line | Folder under `~/Library/Application Support/Bridge/Engines` | Description |
|---|---|---|
| `standard` (default) | `cxwine-11.0` | Wine 11 from CrossOver's LGPL source plus the fixes in `Tools/core-engine/patches`, downloaded by setup |
| `core` | `cxwine-11.0-core-1` | `standard` plus 3 universal zero-pause patches (compatible with DXMT v0.81 and D3DMetal 3.0) |
| `direct` | `cxwine-11.0-direct-1` | `core` plus click-stall fix, raw mouselook, audio hot-swap, and `WINEMAC_DIRECT_SCANOUT` |
| `tuned` | `cxwine-11.0-recall-1.6.7` | Full Recall 1.6.7 patchset paired with Recall's custom DXMT fork |
| `arm64` | `mach9-0.4.0` | Experimental signed native ARM64 Wine + FEX with built-in ARM64 DXMT |

Graphics layers are overlaid onto APFS copy-on-write clones (for example `cxwine-11.0-dxmt-v0.81` or `cxwine-11.0-direct-1-d3dmetal-3.0-3`), created automatically by Bridge when configuring a bottle.

## Building the `standard` Line

On an Apple Silicon Mac with Xcode's command line tools and Homebrew:

```sh
brew install mingw-w64 bison flex freetype gnutls sdl2-compat
Tools/core-engine/build-standard.sh /path/to/work-folder
```

The script downloads two archives and checks their SHA-256: CodeWeavers' published source, and Gcenx's Wine package, from which it takes only the runtime libraries (FreeType, GnuTLS, SDL2, MoltenVK). It builds an Intel engine that runs under Rosetta 2 on macOS 13 or later, tests it with `verify-engine.sh`, and writes the release files to `release/`. It takes about half an hour and 10 GB on an M3.

GitHub Actions runs the same script (`.github/workflows/build-engine.yml`). To use an archive you already have instead of downloading it, set `BRIDGE_ENGINE_ARCHIVE` to its path before `bridge setup`. Its checksum still has to match.

## Building the `core` and `direct` Lines

These lines were built for experiments and are not published. Their scripts expect a working tree that is not part of this repository:

| Path in the repository | What goes there |
|---|---|
| `research/crossover-src/sources/wine` | The unpacked CodeWeavers source |
| `research/build-cx` | A configured and built tree of that source, with an `env.sh` that sets up `PATH` |
| `research/recall-src/recall` | A checkout of Recall `v1.6.7` |

- `Tools/core-engine/build-core.sh`: builds `cxwine-11.0-core-1` with `wine-server-registry-save`, `wine-ntdll-syscall-log`, and `wine-win32u-display-log`.
- `Tools/direct-engine/build-direct.sh`: builds `cxwine-11.0-direct-1`, adding Recall's macOS driver activation/input/audio patches and `Tools/direct-engine/winemac-direct-scanout.patch`.

## Building the `tuned` Line (Recall 1.6.7)

### Pinned Upstream Inputs

- **Recall `v1.6.7`** (`github.com/AsherJN/recall`, commit `9ded771e7c281c8afbca4effaa9758f47e28dd05`): `patches/` directory and build reference.
- **Soju** (`github.com/BCD1210/soju`, commit `3a350b32bf906dd2a509b18c642a5a2676de022a`): `patches/ncrypt-persisted-keys.patch` and `inotify` header.
- **DXMT fork:** `NerRobDog/dxmt@c5dc3a0dfe9108e667da43de871324bd298c9c02` with submodules.

### Build Steps

1. Clone the `standard` source and build directory using APFS copy-on-write (`cp -Rc`).
2. Apply the 10 Wine patches in order (verify each with `git apply --check`):
   `wine-v1-canvas`, `wine-mouselook`, `wine-portable-directory-boolean`, `ncrypt-persisted-keys` (Soju),
   `wine-server-registry-save`, `wine-ntdll-syscall-log`, `wine-win32u-display-log`, `wine-winemac-activation`,
   `wine-audio-devices`, `wine-service-security`.
   (`wine-media-foundation.patch` is omitted.)
3. Run `Tools/tuned-engine/build-wine.sh` for an incremental rebuild.
4. Install to a staging directory (`make install DESTDIR=<stage>`) and overlay onto a copy-on-write clone of `cxwine-11.0` named `cxwine-11.0-recall-1.6.7` using `Tools/tuned-engine/overlay.py` (replaces 35 files).
5. Apply the 7 DXMT patches in order: `dxmt-v1-private`, `dxmt-v1-performance`, `dxmt-portable-metal`, `dxmt-metalfx-upscaling`, `dxmt-shader-pack`, `dxmt-gpu-errors`, `dxmt-stream-output`.
6. Run `Tools/tuned-engine/build-dxmt.sh` (64-bit + `winemetal.so`, ~2.5 min) and `Tools/tuned-engine/build-dxmt.sh win32` (32-bit DLLs).
7. Place the resulting binaries (`d3d11.dll`, `dxgi.dll`, `d3d10core.dll`, `winemetal.dll`, `winemetal.so`) under `Engines/dxmt-recall-1.6.7/{x86_64-windows,i386-windows,x86_64-unix}`.

Tooling verified for steps 5–6: `llvm-mingw` `20251216` (ucrt, macOS universal), LLVM `15.0.7` (`x86_64-apple-darwin21.0`), `meson` `1.12.1`, `ninja` `1.13.2`, Xcode Command Line Tools (`clang` 21, SDK 26.5), and Xcode Metal Toolchain.

> [!IMPORTANT]
> The custom DXMT build calls `macdrv_v1_*` symbols exported by the `tuned` macOS driver. Bridge keeps `dxmt-recall-1.6.7` isolated to the `tuned` engine line.

### Differences from Recall's Official Distribution

- Windows PE binaries are built with `mingw-w64` GCC (Recall uses `llvm-mingw`); macOS binaries use Xcode `clang` with `-g -O2`.
- Unsigned local build without microphone entitlements or `wine-mono`.
- Omits NVIDIA shim libraries (`nvapi64.dll`, `nvngx.dll`, `d3d12.dll`), so DLSS-to-MetalFX translation is not available on the `tuned` DXMT build.

## Notable Patches Included in `tuned`

**Always-on behavior:**

- Forked `wineserver` registry saves (eliminates ~0.1 s stalls every 30 s).
- Lock-free Unix library loading (eliminates 150–400 ms hitches).
- `msync` file-descriptor cleanup fix on thread exit.
- Released font-handle hang fix (addresses installer hangs such as Battle.net).
- macOS driver improvements: avoids redundant display enumeration on clicks and focus changes, hides menu bar and Dock in borderless fullscreen, tracks keyboard layout switches.
- Audio hot-swap support and Bluetooth microphone profile handling.
- Windows service security descriptor persistence and CNG persisted keys.
- DXMT render-target compression retention, non-polling CPU/GPU waits, GPU error recovery, and stream output.

**Opt-in per-game environment variables (`bridge bottle env <bottle> KEY=VALUE`):**

| Variable | Effect |
|---|---|
| `WINEMAC_MOUSELOOK=Game.exe` | Full-rate raw mouse input when the game hides and confines the cursor |
| `WINEMAC_INPUT_VARIANT=precise` | Aligns mouse button events with movement ordering |
| `WINE_GAME_MODE=Game.exe` | Re-executes the target executable inside a macOS Game Mode `.app` bundle |
| `WINE_APP_DPI=192:App.exe` | Per-application DPI override for small launchers on Retina displays |
| `DXMT_PIPELINE_CACHE_PATH=/path/to/dir` | Persistent DXMT pipeline cache (unbounded disk size) |
| `DXMT_PREPARE_SHADERS=1` | Pre-compiles predicted shaders at creation time |
| `DXMT_CONFIG_FILE=Z:\path\dxmt.conf` | Per-game DXMT tuning (`dxgi.presentPacing`, `dxgi.maxFrameLatency`, `d3d11.shaderCompilerThreads`, native fullscreen canvas options) |

## Using Custom Engines in Bridge

```sh
bridge engine list
bridge bottle create <name> --graphics dxmt --engine core
bridge engine set <bottle> direct|core|tuned|standard
bridge bottle env <bottle> WINEMAC_MOUSELOOK=Game.exe
```

When rebuilding Wine or DXMT in place, delete the overlaid graphics clone directory (for example `cxwine-11.0-direct-1-dxmt-v0.81`) so Bridge regenerates it on the next bottle command.

## Verification Notes (2026-12-10)

- Created test bottle on `tuned` + DXMT and verified `wineboot`, engine switching (`standard` ↔ `tuned`), and `wineserver` binary provenance.
- Verified `dxmt-replay-selftest.exe` (64-bit and 32-bit D3D11 compute test): rendered 60 frames with exit code 0 using the rebuilt DXMT DLLs.
- Audited all 17 added patches for network calls, subprocess creation, and input hooks: no outbound network code; no `CGEventTap` or global keyboard hooks; IOHID mouse access is strictly opt-in via `WINEMAC_RAW_SOURCE=hid` and only reads mouse axes and buttons when macOS Input Monitoring is already granted.

## Licensing

Wine and DXMT are licensed under **LGPL-2.1-or-later** (patches applied to them remain under the same license). Recall is licensed under **Apache-2.0**, and Soju is licensed under **GPL-3.0**. Any redistribution of compiled custom Wine or DXMT binaries must include the corresponding source and patch sets in accordance with LGPL/GPL obligations.
