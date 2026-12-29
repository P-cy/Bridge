# MKSS (Per-Game Tuning)

MKSS is Bridge's per-game tuning layer. Rather than altering hardware limits, it maximizes sustained frame stability by:

1. Selecting the fastest graphics translation backend for the game.
2. Applying targeted binary fixes for engine bugs that block Metal backends.
3. Pacing frame output evenly against the display refresh rate.
4. Managing reversible `.ini` and `dxmt.conf` overrides that can be undone without touching the settings you changed yourself.

Core compiled profiles live in `Sources/BridgeCore/MKSS/GameProfile.swift`, while community-contributed game recipes live as JSON files under `Sources/BridgeCore/Resources/recipes/`. Settings are promoted to verified status only after on-device measurement.

```sh
bridge mkss list
bridge mkss apply <bottle> <game>    # Re-apply after Steam updates or verifies game files
bridge mkss status <bottle>
bridge mkss restore <bottle> <game>  # Undo the fix and Bridge's settings; your own settings stay
```

## Skyrim Special Edition (`skyrimse`)

Measured on an Apple M3 MacBook Air at 1710x1107, standing in Helgen, 16 seconds per run, with the Mac cool. "Late" is the share of frames that took longer than 20 ms, which is what you see as stutter.

| Graphics mode | Skyrim's own quality level | FPS | Late frames | Slowest 1% |
|---|---|---:|---:|---:|
| D3DMetal | Ultra | 58 | 0% | 19 ms |
| D3DMetal | Medium | 61 | 0% | 18 ms |
| DXMT | Ultra | 59 | 13% | 26 ms |
| DXMT | Medium | 61 | 2 to 6% | 21 ms |

- **Graphics mode:** D3DMetal. The speed is the same, but frames arrive evenly.
- **Quality:** new installs start on Medium, which used about 9 W for the CPU and GPU together. Ultra used 14 W. Going below Medium did not help: the GPU used less, but the CPU used more (10 to 11 W in total).
- **Heat:** the whole opening ride on Medium, about four and a half minutes, holds 60 FPS for the first two minutes. Then a MacBook Air, which has no fan, slows down to between 50 and 57 FPS.
- **4-byte executable fix:** prevents a double release that crashes Metal backends ([details](skyrim-d3dmetal.md)).

### Rejected Experiments

- **Built-in dynamic resolution (`Skyrim.ini [Display] bEnableAutoDynamicResolution=1`, 70% floor):** GPU frame time regressed from 21.3 ms (33–47 FPS) to 26.9 ms (~33 FPS) in a heavy outdoor scene; removed.
- **DXMT spatial swapchain upscaling (`DXMT_METALFX_SPATIAL_SWAPCHAIN=1`):** Scaled past the native window size on Retina displays, raising menu GPU time from 6.1 ms to 11.1 ms and demoting presentation from `Direct` to `Composited`; removed for Skyrim SE.

## Limits of These Numbers

The table is from short samples, one or two per row. The longest Skyrim run so far is the opening ride. Hours of play have not been tested.
