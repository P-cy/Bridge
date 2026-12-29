# Security Policy

## Download Verification & Trust Model

Bridge separates pinned runtime archives from rolling vendor installers:

- **SHA-256 pinned archives:** Core compatibility engines and translation layers (`cxwine-11.0`, `DXMT`, `DXVK`, `Mach9`, and the Gcenx-repackaged Apple Game Porting Toolkit archive) are verified against pinned **SHA-256 checksums** before extraction.
- **Rolling official vendor installers (HTTPS only, not SHA-256 pinned):** Valve's `SteamSetup.exe` (`cdn.cloudflare.steamstatic.com`) and Microsoft's Visual C++ Redistributable (`aka.ms/vs/17/release/vc_redist.*.exe`) are replaced in place by their vendors on every release, so Bridge downloads them directly over HTTPS from the vendor endpoints without static hashes.
- **Epic Games support (optional):** `bridge epic setup` installs `legendary-gl` from PyPI at a fixed version, but without a pinned hash.
- **`install.sh`:** checks the app archive against the `SHA256SUMS.txt` of the same release, then clears the macOS quarantine flag so the unsigned app can open. If you would rather approve the app yourself, use the `.dmg`.
- **Apple D3DMetal:** Bridge never bundles or redistributes `D3DMetal.framework` binaries. On macOS 26, setup downloads Gcenx's repackaged Game Porting Toolkit to your Mac, where Apple's license terms apply.
- **Embedded Steam helper (`WebHelperWrapper.swift`):** Bridge embeds a small Windows PE32+ launcher compiled from [`Tools/webhelper-wrapper/webhelper_wrapper.c`](Tools/webhelper-wrapper/webhelper_wrapper.c) to pass Chromium GPU flags to `steamwebhelper.exe`. You can inspect the C source and rebuild it with `mingw-w64` (`Tools/webhelper-wrapper/build.sh`).
- **Read-only diagnostics and privacy redaction:** `bridge doctor --deep`, `bridge report`, and `bridge bench` do not require `sudo`. `bridge report` strips local macOS usernames, full names, home paths, SteamID64s, and private LAN IPv4 addresses before output or clipboard copy.

## Reporting a Vulnerability

Please report security issues privately via GitHub Security Advisories on this repository instead of opening a public issue.
