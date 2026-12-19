# QuickMark

Minimal native macOS app for marking up screenshots: boxes, filled boxes, lines, arrows, text and freehand.

<img src="docs/screenshot.png" alt="QuickMark with a box, a filled box and an underline drawn on a screenshot" width="640">

## Install

Requires macOS 15+.

### Homebrew

```sh
brew tap syhner/quick-mark https://github.com/syhner/quick-mark
brew install --cask quickmark
```

The cask clears macOS's quarantine flag on install, so the first launch isn't blocked even though QuickMark isn't notarized.

### Download

1. Download [QuickMark.zip](https://github.com/syhner/quick-mark/releases/latest/download/QuickMark.zip), unzip it and move `QuickMark.app` to Applications.
2. Open it. QuickMark isn't notarized by Apple, so macOS blocks the first launch: click Done, then go to System Settings → Privacy & Security and click Open Anyway.

   Or allow it from Terminal instead: `xattr -d com.apple.quarantine /Applications/QuickMark.app`

### Nix

Try it:

```sh
nix run github:syhner/quick-mark
```

Or install it with nix-darwin (appears in `/Applications/Nix Apps`) or Home Manager:

```nix
# flake inputs
quickmark.url = "github:syhner/quick-mark";

# nix-darwin: environment.systemPackages, Home Manager: home.packages
inputs.quickmark.packages.${pkgs.stdenv.hostPlatform.system}.default
```

### From source

Requires the Xcode Command Line Tools.

```sh
git clone https://github.com/syhner/quick-mark.git
cd quick-mark
./install.sh
```

Installs to `~/Applications/QuickMark.app`. Delete it to uninstall.

## Use

Open an image with Finder's Open With, by dragging it onto the Dock icon or the launch window, with Cmd+O, or paste one with Cmd+V. Launching QuickMark on its own opens the image on the clipboard, if there is one.

| Key | Action |
|---|---|
| F | Filled box |
| B | Box |
| A | Arrow (hold Shift to keep it horizontal or vertical) |
| L | Line (hold Shift to keep it horizontal or vertical) |
| P | Pen |
| T | Text (click and type; Return, Escape or clicking away finishes it, Option+Return starts a new line) |
| Cmd+Z / Cmd+Shift+Z | Undo / redo |
| Cmd+S | Overwrite the original (pasted images ask where to save) |
| Cmd+Shift+S | Save as a new file |
| Cmd+C | Copy the marked-up image |

Closing a window copies the marked-up image. Closing or quitting never asks to save: unsaved marks are discarded from the file. Closing the last window quits.

## Test

```sh
swift run QuickMarkTests
```

Drives the app through real key, mouse, Dock-click and clipboard events. Windows flash on screen while it runs; the clipboard is restored afterwards.

## Release

`scripts/release.sh` builds `.build/QuickMark.zip`, the universal app attached to each GitHub release, and prints its SHA-256. After publishing the release, set `version` and `sha256` in [the cask](Casks/quickmark.rb).

## License

MIT
