# AlphaCode.app for macOS

`scripts/macos/build-app.sh` packages AlphaCode as a regular macOS application, `AlphaCode.app`, that opens the desktop workbench (`alphacode --gui`, a native WKWebView window) from Finder, Launchpad, Spotlight or the Dock. The same bundle carries the command-line binary.

## Build

On a Mac with Node.js and the Rust toolchain:

```bash
scripts/macos/build-app.sh            # UI + release binary -> dist/macos/AlphaCode.app and a .dmg
scripts/macos/build-app.sh --no-dmg   # app and a .zip only
scripts/macos/build-app.sh --skip-ui  # reuse src/cli/gui/ui/dist from an earlier build
```

A release build needs several GB of free disk space. To package a binary you already have (for example the one `scripts/install.sh` installed, which ships with the GUI built in) without compiling anything:

```bash
scripts/macos/build-app.sh --binary ~/.local/bin/alphacode
```

Output goes to `dist/macos/` (git-ignored): `AlphaCode.app`, `AlphaCode-<version>-macos-<arch>.dmg` (or `.zip` when no disk image can be made) and a `.sha256` file. Drag the app to `/Applications` or `~/Applications`.

If `hdiutil` cannot create the disk image (it waits forever when the system's `diskimages-helper` is stuck; restarting the Mac clears that), the script stops it after `DMG_TIMEOUT` seconds (300 by default) and writes a `.zip` instead.

## Layout

| Path in the bundle | What it is |
|---|---|
| `Contents/MacOS/AlphaCodeLauncher` | Entry point: sets a usable `PATH` (Finder starts apps with a minimal one), starts in your home folder and runs `alphacode --gui` |
| `Contents/MacOS/alphacode` | The AlphaCode binary; also usable as the CLI |
| `Contents/Resources/AlphaCode.icns` | `assets/app-icons/Alphacode.icns` |

The launcher is deliberately not called `AlphaCode`: macOS file systems are case-insensitive, so it would overwrite the `alphacode` binary.

The workbench starts in your home folder, so it opens your last saved workspace; use **Open Folder** to pick another. To start it somewhere else, set `ALPHACODE_GUI_LAUNCH_DIR`.

To use the bundled binary from a terminal:

```bash
ln -s /Applications/AlphaCode.app/Contents/MacOS/alphacode ~/.local/bin/alphacode
```

## Signing and Gatekeeper

The app is ad-hoc signed (`codesign --sign -`): no certificate, no team or personal identity. A copy built on your own Mac opens normally. A copy downloaded from elsewhere is quarantined; open it the first time with right-click > **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/AlphaCode.app
```

Notarization needs an Apple Developer ID and is out of scope for this script.

## Privacy of the build

Nothing leaves the Mac while building. The binary is compiled with `--remap-path-prefix`, so panic and debug paths do not contain your home folder or user name, and symbols are stripped. The bundle is ad-hoc signed without an identity, extended attributes are cleared, no `.DS_Store` files are written, and the disk image or zip is created without resource forks, extended attributes or ACLs.

The compile also runs through a neutral alias of the checkout (`/private/tmp/alphacode-build`, or `ALPHACODE_BUILD_ALIAS`), because `env!("CARGO_MANIFEST_DIR")` is baked into the binary and path remapping does not cover it. The script then scans the binary and refuses to package it if a local path fragment is still present.
