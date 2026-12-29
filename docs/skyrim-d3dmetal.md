# Skyrim SE on D3DMetal and DXMT: startup crash and fix

## Symptom
SkyrimSE.exe 1.7.104 crashes a few seconds after start on D3DMetal (and on
DXMT, where it shows "Pure virtual function called"). DXVK on the same engine
and bottle works.

- Access violation at `SkyrimSE.exe+0x100F1E9` (VA `0x14100F1E9`), main thread.
- The function at `0x14100F190` releases three COM pointers held in a struct
  (refcount at `+0x20`): `+0x10`, `+0x0`, `+0x8`, then the same three again.
  The second `Release` on `+0x0` calls into an object that is already freed.
- The freed object's first 8 bytes hold a macOS malloc free-list pointer
  (`(ptr >> 4) | tag << 60`, e.g. `0x200007f7fb3cc7f8`), so `rax` (the vtable)
  is garbage like `0x5000000000000000`.
- Not caused by the intro video: disabling it (`sIntroSequence=`) changes
  nothing. Adding a working WMA decoder (winegstreamer) did not stop it either.
- The same crash on 1.7.104 with D3DMetal is reported on the CodeWeavers forum;
  CrossOver users switch to DXVK.

## Fix
Four bytes, each `JE` (0x74) -> `JMP` (0xEB), skipping the duplicate releases.
File offsets (same bytes in 1.6.1170 and 1.7.104; the original sequence at each
site is `74 06 48 8b 01 ff 50 10`):

| file offset | VA          |
|-------------|-------------|
| 0x100e5b8   | 0x14100F1B8 |
| 0x100e5c6   | 0x14100F1C6 |
| 0x100e5f3   | 0x14100F1F3 |
| 0x100f290   | 0x14100FE90 |

Source of the offsets: github.com/CleversonBamberg/skyrim-mac,
`tools/patch_skyrimse_exe.py`. The backup is kept next to the game as
`SkyrimSE.exe.bridge-original`. A Steam "verify files" or game update restores
the original exe, so the patch has to be re-applied (only when all four sites
still hold the original bytes).

## Result
With the patch the game starts and plays on both D3DMetal and DXMT. Measurements
are in [mkss.md](mkss.md).

## Known limits
- Skipping the duplicate releases may leak a little memory over a long session.
