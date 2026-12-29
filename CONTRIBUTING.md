# Contributing to Bridge

Contributions to Bridge are welcome, including game compatibility recipes, bug fixes, performance measurements, and localization improvements.

## Adding a Game Recipe

Most game compatibility updates do not require editing Swift code. Recipes live as JSON files in `Sources/BridgeCore/Resources/recipes/`.

1. Create `<steamAppID>-<slug>.json` (for example, `1245620-elden-ring.json`).
2. Populate the recipe schema:

```json
{
  "id": "elden-ring",
  "steamAppID": 1245620,
  "name": "ELDEN RING",
  "status": "playable",
  "recommendedBackend": "d3dmetal",
  "metalFX": false,
  "launchArguments": [],
  "requiredRuntimes": ["vcrun2022"],
  "notes": "Offline mode works; Easy Anti-Cheat blocks official online play.",
  "presets": []
}
```

3. Run the test suite locally to validate schema decoding and bundling:

```sh
swift test
```

4. Open a pull request listing the Mac model, unified memory, macOS version, resolution, backend, and observed frame rate.

## Submitting Performance Measurements

When submitting or updating performance claims, include:

- Mac model and chip (for example, MacBook Air 15" M3, 16 GB)
- macOS version
- Graphics backend (`d3dmetal` or `dxmt`) and upscaling configuration
- Sustained frame metrics collected after 10–15 minutes of gameplay (`bridge bench run`)

## Code Standards & Licensing

- Follow standard Swift API Design Guidelines and verify all tests pass with `swift test`.
- Do not commit proprietary binaries, Apple `D3DMetal.framework` files, copyrighted game assets, or personal system logs.
- All contributions are licensed under the **GNU General Public License v3.0 (GPLv3)** (see [LICENSE](LICENSE)).
