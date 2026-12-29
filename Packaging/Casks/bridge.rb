cask "bridge" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/P-cy/Bridge/releases/download/v#{version}/Bridge-macOS.dmg"
  name "Bridge"
  desc "Native macOS game launcher for Apple Silicon Macs"
  homepage "https://github.com/P-cy/Bridge"

  depends_on macos: ">= :sequoia"
  depends_on arch: :arm64

  app "Bridge.app"
  binary "#{appdir}/Bridge.app/Contents/MacOS/bridge"

  caveats <<~EOS
    Bridge is ad-hoc signed rather than Apple notarized. If macOS blocks
    the first launch, run:
      xattr -dr com.apple.quarantine /Applications/Bridge.app

    On macOS 26, setup downloads Apple's Game Porting Toolkit (repackaged
    by Gcenx) to your Mac, where Apple's license terms apply.
  EOS
end
