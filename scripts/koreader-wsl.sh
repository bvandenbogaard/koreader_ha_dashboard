#!/usr/bin/env bash
# Develop the plugin against a KOReader install on Linux / WSL2.
#
# Symlinks this checkout's ha_dashboard.koplugin into KOReader's user plugin
# folder, so edits made on the Windows side are picked up after a KOReader restart.
#
# Usage (from the repo root, in Windows or inside WSL):
#   wsl bash scripts/koreader-wsl.sh          link the plugin and start KOReader
#   wsl bash scripts/koreader-wsl.sh link     only (re)create the symlink
#   wsl bash scripts/koreader-wsl.sh check    syntax-check the plugin's Lua files
#   wsl bash scripts/koreader-wsl.sh unlink   remove the symlink again
#
# Environment overrides:
#   KOREADER_DATA_DIR  KOReader's user data dir (default: ~/.config/koreader)
#   KOREADER_LIB_DIR   KOReader's install dir   (default: /usr/lib/koreader)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_NAME="ha_dashboard.koplugin"
PLUGIN_SRC="$REPO_DIR/$PLUGIN_NAME"
DATA_DIR="${KOREADER_DATA_DIR:-$HOME/.config/koreader}"
LIB_DIR="${KOREADER_LIB_DIR:-/usr/lib/koreader}"
PLUGIN_LINK="$DATA_DIR/plugins/$PLUGIN_NAME"

link_plugin() {
    mkdir -p "$DATA_DIR/plugins"
    if [ -e "$PLUGIN_LINK" ] && [ ! -L "$PLUGIN_LINK" ]; then
        echo "error: $PLUGIN_LINK exists and is not a symlink; move it out of the way first." >&2
        exit 1
    fi
    ln -sfn "$PLUGIN_SRC" "$PLUGIN_LINK"
    echo "Linked $PLUGIN_LINK -> $PLUGIN_SRC"
}

unlink_plugin() {
    if [ -L "$PLUGIN_LINK" ]; then
        rm "$PLUGIN_LINK"
        echo "Removed $PLUGIN_LINK"
    else
        echo "No symlink at $PLUGIN_LINK"
    fi
}

check_plugin() {
    local luajit="$LIB_DIR/luajit" failed=0 f
    if [ ! -x "$luajit" ]; then
        echo "error: $luajit not found; set KOREADER_LIB_DIR." >&2
        exit 1
    fi
    for f in "$PLUGIN_SRC"/*.lua; do
        # Compile only (loadfile doesn't run the file); path passed via env to avoid quoting issues.
        if LUA_FILE="$f" "$luajit" -e 'local ok, err = loadfile(os.getenv("LUA_FILE")); if not ok then io.stderr:write(err, "\n"); os.exit(1) end'; then
            echo "ok    $(basename "$f")"
        else
            failed=1
        fi
    done
    return "$failed"
}

case "${1:-run}" in
    link)   link_plugin ;;
    unlink) unlink_plugin ;;
    check)  check_plugin ;;
    run)
        check_plugin
        link_plugin
        if ! command -v koreader >/dev/null; then
            echo "error: koreader is not on PATH; install the KOReader .deb package." >&2
            exit 1
        fi
        exec koreader
        ;;
    *)
        echo "usage: $0 [run|link|unlink|check]" >&2
        exit 2
        ;;
esac
