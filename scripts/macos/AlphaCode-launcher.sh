#!/bin/bash
# AlphaCode.app entry point (Contents/MacOS/AlphaCodeLauncher). It must not be
# named AlphaCode: macOS file systems are case-insensitive, so that would be the
# same file as the bundled `alphacode` binary.
# Finder starts apps with a bare PATH and cwd "/",
# so give the agent the usual tool locations and start it in the home folder
# (the GUI lets the user pick a workspace from there).
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -x /usr/libexec/path_helper ]; then
  eval "$(/usr/libexec/path_helper -s)"
fi
for dir in /opt/homebrew/bin /opt/homebrew/sbin /usr/local/bin "$HOME/.cargo/bin" "$HOME/.local/bin"; do
  case ":$PATH:" in *":$dir:"*) ;; *) [ -d "$dir" ] && PATH="$dir:$PATH" ;; esac
done
export PATH
export ALPHACODE_GUI_LAUNCH_DIR="${ALPHACODE_GUI_LAUNCH_DIR:-$HOME}"
cd "$ALPHACODE_GUI_LAUNCH_DIR" 2>/dev/null || cd "$HOME"
exec "$HERE/alphacode" --gui "$@"
