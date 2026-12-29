# Third-Party Licenses & Acknowledgments

Bridge itself is licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE).

Bridge links against, builds upon, or downloads on demand the following open-source and vendor software components. None of Apple's proprietary Game Porting Toolkit (`D3DMetal.framework`) binaries are bundled in this repository or its release archives.

| Component | License | How Bridge Uses It | Source / Project |
|---|---|---|---|
| **swift-argument-parser** | Apache-2.0 | SwiftPM dependency compiled into the `bridge` CLI | [apple/swift-argument-parser](https://github.com/apple/swift-argument-parser) |
| **CrossOver Wine Source** | LGPL-2.1-or-later | Wine 11 source that Bridge's `cxwine-11.0` engine is built from. Setup downloads the engine; its full source is attached to the same release | [codeweavers.com/crossover/source](https://www.codeweavers.com/crossover/source) |
| **Gcenx macOS Wine Builds** | LGPL-2.1-or-later | Source of the runtime libraries inside the engine (GnuTLS, FreeType, SDL2, MoltenVK and what they need). Each one is listed in the engine's own `THIRD-PARTY-LICENSES.txt` | [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds) |
| **DXMT** | MIT / LGPL-2.1 | Direct3D 10/11-to-Metal translation layer downloaded on demand (SHA-256 verified) | [3Shain/dxmt](https://github.com/3Shain/dxmt) |
| **DXVK-macOS** | zlib | Direct3D 9/10/11-to-Vulkan translation layer downloaded on demand (SHA-256 verified) | [Gcenx/DXVK-macOS](https://github.com/Gcenx/DXVK-macOS) |
| **Apple Game Porting Toolkit (D3DMetal)** | Apple Evaluation License | Never bundled or redistributed; downloaded onto the user's Mac by setup on macOS 26, or when `d3dmetal` is selected (repackaged tarball by [Gcenx/game-porting-toolkit](https://github.com/Gcenx/game-porting-toolkit), SHA-256 verified) | [developer.apple.com](https://developer.apple.com/games/game-porting-toolkit/) |
| **skyrim-mac** | MIT | The idea of wrapping `steamwebhelper` (`Tools/webhelper-wrapper/webhelper_wrapper.c`) and the four byte offsets of the Skyrim SE crash fix | [CleversonBamberg/skyrim-mac](https://github.com/CleversonBamberg/skyrim-mac) |
| **Recall** | Apache-2.0 | Reference for Wine macOS driver and frame-pacing research | [AsherJN/recall](https://github.com/AsherJN/recall) |
| **Mach9** | LGPL-2.1 / MIT | Optional experimental ARM64 Wine + FEX engine (`bridge arm64 install`, SHA-256 verified) | [athei/mach9](https://github.com/athei/mach9) |
| **Legendary** | GPL-3.0 | Optional open-source Epic Games Store CLI (`bridge epic`) | [derrod/legendary](https://github.com/derrod/legendary) |
| **Microsoft Visual C++ Redistributable** | Microsoft Software License Terms | Downloaded from Microsoft (`aka.ms`) when a game needs it, or with `bridge runtime install` | [learn.microsoft.com](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) |
| **Steam Client Installer** | Valve Steam Subscriber Agreement | Downloaded directly from Valve's CDN (`cdn.cloudflare.steamstatic.com`) on demand during setup | [store.steampowered.com](https://store.steampowered.com/) |

## LGPL-2.1 Source Offer for Built Wine Engines

Every engine release on GitHub has the exact Wine source it was built from attached (`cxwine-11.0-source.tar.xz`). The build script is `Tools/core-engine/build-standard.sh`.
