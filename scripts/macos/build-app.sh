#!/usr/bin/env bash
# build-app.sh -- package AlphaCode as a native macOS app (AlphaCode.app + .dmg).
#
# Everything happens on this Mac: nothing is uploaded, signed with a developer
# identity, or notarized. The output goes to dist/macos/ (git-ignored).
#
#   scripts/macos/build-app.sh            # build UI + release binary, make .app and .dmg
#   scripts/macos/build-app.sh --no-dmg   # .app only
#   scripts/macos/build-app.sh --skip-ui  # reuse an existing src/cli/gui/ui/dist
#   scripts/macos/build-app.sh --binary PATH  # wrap an existing alphacode binary
#                                             # (e.g. the one install.sh put in
#                                             # ~/.local/bin); no UI or cargo build
#
# When no disk image can be made (hdiutil waits on a stuck diskimages-helper,
# for example), a .zip of the app is written instead.
#
# The app opens the desktop GUI (`alphacode --gui`, a native WKWebView window).
# The bundled binary also works as the terminal CLI:
#   /Applications/AlphaCode.app/Contents/MacOS/alphacode
#
# Privacy: the binary is built with --remap-path-prefix so it does not carry
# this machine's home folder or user name in panic/debug paths, the bundle is
# ad-hoc signed (no identity), extended attributes are cleared, and no
# .DS_Store files are written into the bundle or the disk image.
set -euo pipefail

[ "$(uname -s)" = Darwin ] || { echo "build-app.sh runs on macOS only" >&2; exit 1; }

MAKE_DMG=1
BUILD_UI=1
PREBUILT=""
DMG_TIMEOUT="${DMG_TIMEOUT:-300}"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-dmg) MAKE_DMG=0 ;;
    --skip-ui) BUILD_UI=0 ;;
    --binary)
      [ "$#" -ge 2 ] || { echo "--binary needs a path" >&2; exit 2; }
      PREBUILT="$2"; shift ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
if [ -n "$PREBUILT" ]; then
  [ -x "$PREBUILT" ] || { echo "not an executable: $PREBUILT" >&2; exit 1; }
  file -b "$PREBUILT" | grep -q "Mach-O" || { echo "not a macOS binary: $PREBUILT" >&2; exit 1; }
  "$PREBUILT" --help 2>/dev/null | grep -q -- "--gui" || echo "warning: $PREBUILT does not list --gui; the app needs a build with the desktop GUI" >&2
fi

# Run a command with a deadline (macOS has no `timeout`; perl does).
with_deadline() {
  local seconds="$1"; shift
  perl -e 'my $s = shift; alarm $s; exec @ARGV or die "exec: $!"' "$seconds" "$@"
}

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="$ROOT/dist/macos"
APP="$OUT/AlphaCode.app"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)"
ARCH="$(uname -m)"

echo "[1/5] Frontend UI"
if [ -n "$PREBUILT" ]; then
  echo "      skipped (--binary: the UI is already embedded)"
elif [ "$BUILD_UI" = 1 ]; then
  (
    cd src/cli/gui/ui
    if [ -f package-lock.json ]; then npm ci --no-audit --no-fund; else npm install --no-audit --no-fund; fi
    npm run build
  )
elif [ ! -d src/cli/gui/ui/dist ]; then
  echo "--skip-ui given but src/cli/gui/ui/dist does not exist" >&2
  exit 1
fi

echo "[2/5] Release binary ($ARCH)"
if [ -n "$PREBUILT" ]; then
  BIN="$PREBUILT"
  ARCH="$(lipo -archs "$BIN" 2>/dev/null | tr ' ' '-')"
  [ -n "$ARCH" ] || ARCH="$(uname -m)"
  echo "      using $BIN ($ARCH)"
else
  # Map local absolute paths to neutral prefixes so the binary carries no
  # user name or folder layout from this machine.
  REMAP="--remap-path-prefix=$ROOT=/alphacode --remap-path-prefix=$HOME=/build"
  export RUSTFLAGS="${RUSTFLAGS:-} $REMAP"
  export CARGO_PROFILE_RELEASE_STRIP="${CARGO_PROFILE_RELEASE_STRIP:-symbols}"
  # env!("CARGO_MANIFEST_DIR") is compiled into the binary and is not covered
  # by --remap-path-prefix, so build through a neutral alias of the checkout.
  ALIAS="${ALPHACODE_BUILD_ALIAS:-/private/tmp/alphacode-build}"
  if [ -e "$ALIAS" ] && [ ! -L "$ALIAS" ]; then
    echo "$ALIAS exists and is not a symlink; set ALPHACODE_BUILD_ALIAS" >&2; exit 1
  fi
  ln -sfn "$ROOT" "$ALIAS"
  export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/target}"
  (cd "$ALIAS" && cargo build --release --locked --bin alphacode --manifest-path "$ALIAS/Cargo.toml")
  BIN="$CARGO_TARGET_DIR/release/alphacode"
  [ -x "$BIN" ] || { echo "build produced no binary at $BIN" >&2; exit 1; }
  # Refuse to package a binary that still names this machine's folders. The
  # compiler may split a path into 8-byte pieces, so look for a piece as well.
  for NEEDLE in "$HOME/" "${ROOT:8:8}"; do
    [ "${#NEEDLE}" -ge 8 ] || continue
    if LC_ALL=C grep -a -q -F -- "$NEEDLE" "$BIN"; then
      echo "binary still contains a local path fragment; not packaging" >&2; exit 1
    fi
  done
fi

echo "[3/5] App bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/alphacode"
cp "$ROOT/scripts/macos/AlphaCode-launcher.sh" "$APP/Contents/MacOS/AlphaCodeLauncher"
chmod 755 "$APP/Contents/MacOS/AlphaCodeLauncher" "$APP/Contents/MacOS/alphacode"
cmp -s "$BIN" "$APP/Contents/MacOS/alphacode" || { echo "bundled binary does not match $BIN" >&2; exit 1; }
cp "$ROOT/assets/app-icons/Alphacode.icns" "$APP/Contents/Resources/AlphaCode.icns"
sed "s/@VERSION@/$VERSION/g" "$ROOT/scripts/macos/Info.plist.in" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "[4/5] Clean + ad-hoc sign"
find "$APP" -name .DS_Store -delete
xattr -cr "$APP"
# Ad-hoc signature: no certificate, no identity, nothing personal embedded.
codesign --force --deep --sign - "$APP/Contents/MacOS/alphacode"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

ARCHIVE=""
if [ "$MAKE_DMG" = 1 ]; then
  echo "[5/5] Disk image"
  DMG="$OUT/AlphaCode-$VERSION-macos-$ARCH.dmg"
  STAGE="$(mktemp -d)"
  trap 'rm -rf "$STAGE"' EXIT
  ditto --norsrc --noextattr "$APP" "$STAGE/AlphaCode.app"
  ln -s /Applications "$STAGE/Applications"
  rm -f "$DMG"
  if with_deadline "$DMG_TIMEOUT" hdiutil create -quiet -volname "AlphaCode" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"; then
    xattr -c "$DMG" 2>/dev/null || true
    ARCHIVE="$DMG"
  else
    rm -f "$DMG"
    echo "      no disk image (hdiutil failed or did not finish in ${DMG_TIMEOUT}s); writing a .zip instead" >&2
  fi
else
  echo "[5/5] Disk image skipped (--no-dmg); writing a .zip"
fi
if [ -z "$ARCHIVE" ]; then
  ARCHIVE="$OUT/AlphaCode-$VERSION-macos-$ARCH.zip"
  rm -f "$ARCHIVE"
  # Data only: no extended attributes, resource forks (._ files) or ACLs.
  ditto -c -k --keepParent --norsrc --noextattr --noacl "$APP" "$ARCHIVE"
fi
(cd "$OUT" && shasum -a 256 "$(basename "$ARCHIVE")" > "$(basename "$ARCHIVE").sha256")
echo "Archive: $ARCHIVE"

echo "App: $APP"
echo "Install: drag AlphaCode.app to /Applications (or ~/Applications)."
