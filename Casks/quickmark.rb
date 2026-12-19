cask "quickmark" do
  version "0.3.0"
  sha256 "fc3474c409e7e13956631135a5ff2d0a11d6c2c04117f77b545a3c233a488ef6"

  url "https://github.com/syhner/quick-mark/releases/download/v#{version}/QuickMark.zip"
  name "QuickMark"
  desc "Minimal app for marking up screenshots"
  homepage "https://github.com/syhner/quick-mark"

  depends_on macos: :sequoia

  app "QuickMark.app"

  # QuickMark isn't notarized: clear quarantine so macOS doesn't block the first launch.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/QuickMark.app"]
  end

  zap trash: [
    "~/Library/Preferences/io.github.syhner.QuickMark.plist",
    "~/Library/Saved Application State/io.github.syhner.QuickMark.savedState",
  ]
end
