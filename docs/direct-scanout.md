# Direct Scanout, Frame Pacing, and ARM64 Architecture

Design notes covering presentation optimization, input handling, thermal pacing, and experimental ARM64 Wine + FEX support in Bridge.

## Measured Baseline

Baseline metrics collected inside a populated 15-Pal base on a fanless Apple Silicon laptop with 16 GB of memory:

- **Configuration:** `core` Wine 11 (`cxwine-11.0-core-1`) + D3DMetal 3.0 + MetalFX (`D3DM_ENABLE_METALFX=1`, `CX_ACTIVE_GRAPHICS_BACKEND=d3dmetal`, `D3DM_SUPPORT_DXR=0`) + macOS Game Mode (`Palworld-Win64-Shipping.app`) + `1710×1107` logical resolution.
- **Engine note:** `core` is an experimental engine that is not published. The `standard` engine that setup downloads may be slower.
- **Measured result:** 44–60 FPS, 15.5–17.4 ms GPU frame time, 77% GPU utilization, 7.29 GB application memory, thermal pressure level 1.

Before modifying an existing bottle's configuration, `bridge snapshot save <bottle> <name>` captures `bottle.json`, `user.reg`, and game `.ini` files under `~/Library/Application Support/Bridge/Backups/` for one-command rollback.

---

## 1. Visual Quality vs. GPU Frame Time

With ~3–4 ms of unused GPU headroom observed at 77% utilization, preset profiles separate zero-cost sharpness adjustments from higher-cost shading changes:

- **Low-cost sharpness tuning:** `D3DM_LOD_BIAS` (`-0.5` to `-0.75` mipmap bias compensation for MetalFX), `r.MaxAnisotropy=16`, `r.Tonemapper.Sharpen=0.7`–`1.0`, `r.SceneColorFringeQuality=0`, and `r.FilmGrain=0`.
- **Tiered presets (`dx12-max-smooth`, `dx12-smooth-pretty`, `dx12-sharp-60`):** adjust `sg.TextureQuality`, `r.Streaming.PoolSize`, `DLSSMode`, and shadow cascade resolution (`r.Shadow.MaxResolution=1024`, `r.Shadow.CSM.MaxCascades=2`) while keeping volumetric fog/clouds disabled to preserve frame pacing on 16 GB unified memory.

## 2. Direct Scanout and macOS Window Driver (`direct` Engine)

When Metal HUD reports `Composited` presentation, macOS WindowServer consumes additional CPU and adds compositor latency. The `direct` engine line (`Tools/direct-engine/build-direct.sh`) combines the `core` patches with:

- Recall's `wine-winemac-activation`, `wine-mouselook` (`WINEMAC_MOUSELOOK`), and `wine-audio-devices` patches.
- Bridge's `winemac-direct-scanout.patch`, which clears opaque backing layers above the Metal layer when `WINEMAC_DIRECT_SCANOUT=1` is enabled so macOS can promote presentation from `Composited` to `Direct`.
- Elimination of ~16 ms display re-read stalls on mouse clicks and cursor confinement during 3D camera look.
- Detection of macOS Stage Manager (`com.apple.WindowManager GloballyEnabled`) in `bridge doctor --deep`, since left-edge pointer triggers can pull focus out of fullscreen games.

## 3. Frame Pacing and Upscaling Tradeoffs

- **60 Hz display pacing:** On a 60 Hz panel, VSync paired with DLSS-to-MetalFX produces consistent frame intervals without tearing. Arbitrary intermediate frame caps (40 or 45 FPS) introduce judder on 60 Hz displays.
- **Frame generation:** D3DMetal 3.0 exposes `MTLFXFrameInterpolator` symbols, though real-world game interpolation remains unproven on 3.0. AMD FSR Frame Generation adds latency and requires a healthy base frame rate (~60 FPS) to avoid artifacts.

## 4. Automatic Background Throttling

During `bridge steam launch` and `bridge play`, Bridge monitors active processes in the bottle and automatically applies `taskpolicy -b` to `steamwebhelper_real.exe` and `EpicWebHelper.exe` whenever a game process is detected, restoring normal priority on exit.

## 5. Experimental Native ARM64 Wine + FEX (`arm64` Engine Line)

Bridge includes isolated support for signed, notarized native ARM64 Wine + FEX builds (`Mach9 0.4.0`, `EngineLine.arm64`) in a separate engine family (`arm64`):

- Keeps x86_64 DLL overlays out of the notarized ARM64 bundle and sets `FEX_HARDWARE_TSO_STAY_ON=1`.
- Supports built-in ARM64 DXMT for DirectX 10/11 titles on macOS 26.
- ARM64 D3DMetal 4 requires macOS 27 or later; Rosetta-based `standard`/`core`/`direct` engines remain the primary path for DirectX 12 games on macOS 26.
