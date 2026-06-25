#!/usr/bin/env bash
# =============================================================================
# Screenr — Uninstaller
# =============================================================================
set -euo pipefail

INSTALL_DIR="$HOME/.local/share/screenr"
EXTENSION_DIR="$HOME/.local/share/gnome-shell/extensions/screenr@screenr"
BASE="org.gnome.settings-daemon.plugins.media-keys"

echo "Removing Screenr..."

# Remove keybindings
for slot in screenr-toggle screenr-screenshot screenr-mic; do
    path="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/$slot/"
    gsettings reset "${BASE}.custom-keybinding:$path" name    2>/dev/null || true
    gsettings reset "${BASE}.custom-keybinding:$path" command 2>/dev/null || true
    gsettings reset "${BASE}.custom-keybinding:$path" binding 2>/dev/null || true
done

# Remove our slots from the list
CURRENT=$(gsettings get $BASE custom-keybindings 2>/dev/null | \
    tr -d "[]'" | tr ',' '\n' | grep -v "screenr" | grep -v "^$")
NEW_LIST="[$(echo "$CURRENT" | tr '\n' ',' | sed 's/,$//')]"
gsettings set $BASE custom-keybindings "$NEW_LIST" 2>/dev/null || true

# Disable and remove extension
gnome-extensions disable screenr@screenr 2>/dev/null || true
rm -rf "$EXTENSION_DIR"

# Remove scripts
rm -rf "$INSTALL_DIR"
rm -f "$HOME/.local/bin/screenr-record"
rm -f "$HOME/.local/bin/screenr-screenshot"
rm -f "$HOME/.local/bin/screenr-mic-select"

echo "Done. Config kept at ~/.config/screenr/ (remove manually if needed)."
