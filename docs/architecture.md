# Engine and Graphics Architecture

This document summarizes the engine layers, graphics backends, display configuration, and read-only telemetry implemented in Bridge.

## 1. Graphics and Wine Feature Comparison

| Component | CrossOver 26.3.0 | Bridge | Status |
|---|---|---|---|
| Wine 11.0 + MSync + Rosetta patches | CrossOver 26.3.0 | `cxwine-11.0` (built from `crossover-sources-26.3.0.tar.gz`) | Parity |
| D3DMetal | D3DMetal 3.0 | `cxwine-11.0-d3dmetal-3.0-3` (identical `D3DMetal.framework` and helpers) | Parity |
| DXMT | v0.72-25 | **v0.81** (2026-12-08, DLSS and stability fixes) | Newer upstream release |
| Hardware GPU Scheduling (`CW HACK 24905`) | `cxcompatdb.so` sets `CX_ACTIVE_GRAPHICS_BACKEND` | `WineRunner` sets `CX_ACTIVE_GRAPHICS_BACKEND=<backend>` automatically | Parity |
| DLSS-to-MetalFX upscaling | GUI DLSS toggle | `bridge metalfx <bottle> on` (`D3DM_ENABLE_METALFX=1` / `DXMT_ENABLE_NVEXT=1`) | Parity |
| MetalFX frame interpolation | Present in D3DMetal 3.0 (experimental) | Exposed via `D3DM_ENABLE_METALFX=1` + `CX_ACTIVE_GRAPHICS_BACKEND=d3dmetal` (`MTLFXFrameInterpolator` available under Rosetta; in-game stability remains experimental) | Parity |

## 2. Core Capabilities

1. **Zero-pause `core` Wine 11 engine (`cxwine-11.0-core-1`, `Tools/core-engine/build-core.sh`)**
   - Applies three universal patches on top of CrossOver 26.3.0 Wine 11 (`wine-server-registry-save`, `wine-ntdll-syscall-log`, `wine-win32u-display-log`) while keeping the macOS driver and `d3dmetal.c` unchanged.
   - Removes periodic ~100 ms `wineserver` registry-save pauses (every 30 s) and 150–400 ms Unix library load stalls, resolves an `msync` file-descriptor bug, and adds the `WINE_GAME_MODE` exec hook for both DXMT v0.81 and D3DMetal 3.0.
2. **macOS Game Mode launcher bundles (`bridge gamemode`)**
   - Generates ad-hoc signed `.app` bundles (omitting `--options runtime`, which would reject unsigned `ntdll.so` and `DYLD_*` variables) declaring `LSSupportsGameMode = true` and `LSApplicationCategoryType = public.app-category.action-games`.
3. **1920×1080 display mode unlock on Retina laptop panels (`bridge display`)**
   - Verified on `cxwine-11.0`: on a 1710×1107 @ 2x panel, Wine rejects 1920×1080 (`DISP_CHANGE_BADMODE`) unless both `HKCU\Software\Wine\Mac Driver\RetinaMode="Y"` and `HKCU\Software\Wine\X11 Driver\EmulateModeset="Y"` are configured.
   - `bridge display set <bottle> 1080p` writes both keys. When enabled, select Exclusive Fullscreen 1920×1080 in-game rather than Borderless Desktop (which renders at 3420×2214).
4. **Steam background power throttling (`bridge steam throttle <bottle> on|off`)**
   - On Macs without a fan the CPU and GPU share a small power budget, so background CPU activity leaves less for the GPU.
   - Demotes only `steamwebhelper_real.exe` (and `EpicWebHelper.exe`) via `taskpolicy -b` (`PRIO_DARWIN_BG`), leaving `Steam.exe`, `wineserver`, and game executables untouched.
5. **MKSS per-game tuning (`bridge mkss`)**
   - Supports `%LOCALAPPDATA%` (`AppData/Local/...`), symlink-deduplicated Windows user lookup, UTF-16 BOM checks, Unreal struct-value protection, running-game guards, automatic backups with `bridge mkss restore`, bottle-scoped `DXMT_CONFIG_FILE`, and `--experimental` gating for unmeasured profiles.
   - Palworld 1.1.1 (2026-12-21) ships with native DLSS + DLSSG and AMD FSR + FSR Frame Generation (introduced in 1.1 on 2026-12-15).
   - Available test variants:
     - `dx11-dxmt`: `-dx11` on DXMT v0.81 + `DXMT_ENABLE_NVEXT=1`
     - `dx11-dxmt-spatial`: `-dx11` on DXMT v0.81 + `DXMT_METALFX_SPATIAL_SWAPCHAIN=1` (1.5x 720p to 1080p spatial MetalFX)
     - `dx12-d3dmetal`: `-dx12` on D3DMetal 3.0 + `D3DM_ENABLE_METALFX=1` + `CX_ACTIVE_GRAPHICS_BACKEND=d3dmetal`
     - `dx12-d3dmetal-nodxr`: `dx12-d3dmetal` with `D3DM_SUPPORT_DXR=0`
     - `dx11-dxmt-lowfog`: disables volumetric fog and clouds in `Engine.ini`
6. **Read-only telemetry and benchmarking (`bridge doctor --deep`, `bridge bench`)**
   - Reads macOS thermal pressure (`com.apple.system.thermalpressurelevel`), swap usage, GPU utilization (`ioreg IOAccelerator`), shader cache sizes, loaded graphics libraries (`PROC_PIDREGIONPATHINFO`), and Rosetta `P_TRANSLATED` status without `sudo`.
   - Parses `MTL_HUD_LOG_ENABLED=1` frame logs into cold (0–60 s) and sustained (final 5 min) summaries covering FPS, 1% low, p99, hitches (>50 ms), and median GPU frame time.

## Reference Workflow

```sh
# 1. Inspect system health, thermal state, swap, and bottle readiness
bridge doctor --deep --bottle steam

# 2. Unlock 1920x1080 fullscreen on Retina laptop panels (optional)
bridge display set steam 1080p

# 3. Enable DLSS-to-MetalFX translation
bridge metalfx steam on

# 4. Register a macOS Game Mode bundle for the target executable
bridge gamemode add steam Palworld-Win64-Shipping.exe

# 5. Enable Metal HUD logging for benchmarking
bridge bench setup steam on

# 6. Apply and launch a variant
bridge mkss apply steam palworld --variant dx12-max-smooth
bridge mkss play steam palworld --variant dx12-max-smooth

# 7. Measure sustained frame pacing over 15 minutes
bridge bench run steam --exe Palworld-Win64-Shipping.exe --minutes 15 --csv ~/palworld-bench.csv
```
