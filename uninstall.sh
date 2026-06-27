#!/usr/bin/env bash
# =============================================================================
# Screenr — Uninstaller
# =============================================================================
set -euo pipefail

INSTALL_DIR="$HOME/.local/share/screenr"
EXTENSION_DIR="$HOME/.local/share/gnome-shell/extensions/screenr@screenr"
AUTOSTART_DIR="$HOME/.config/autostart"
SXHKD_CONFIG="$HOME/.config/sxhkd/sxhkdrc-screenr"
BASE="org.gnome.settings-daemon.plugins.media-keys"
CUSTOM_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }

echo ""
echo -e "${RED}  ⏺  Screenr — Uninstaller${NC}"
echo "  ──────────────────────────────────"
echo ""

# Stop sxhkd
info "Stopping sxhkd..."
pkill -f "sxhkd -c.*screenr" 2>/dev/null && success "sxhkd stopped" || success "sxhkd was not running"

# Remove sxhkd config and autostart
info "Removing sxhkd config..."
rm -f "$SXHKD_CONFIG"
rm -f "$AUTOSTART_DIR/screenr-sxhkd.desktop"
success "sxhkd config removed"

# Disable and remove GNOME extension
info "Removing GNOME extension..."
gnome-extensions disable screenr@screenr 2>/dev/null || true
rm -rf "$EXTENSION_DIR"
success "Extension removed"

# Remove GNOME keybindings
info "Removing GNOME keybindings..."
for slot in screenr-toggle screenr-screenshot screenr-mic; do
    gsettings reset "${BASE}.custom-keybinding:${CUSTOM_PATH}/${slot}/" name    2>/dev/null || true
    gsettings reset "${BASE}.custom-keybinding:${CUSTOM_PATH}/${slot}/" command 2>/dev/null || true
    gsettings reset "${BASE}.custom-keybinding:${CUSTOM_PATH}/${slot}/" binding 2>/dev/null || true
done
gsettings set $BASE custom-keybindings "[]" 2>/dev/null || true
success "Keybindings removed"

# Remove scripts and symlinks
info "Removing scripts..."
rm -rf "$INSTALL_DIR"
rm -f "$HOME/.local/bin/screenr-record"
rm -f "$HOME/.local/bin/screenr-screenshot"
rm -f "$HOME/.local/bin/screenr-mic-select"
rm -f "$HOME/.local/bin/screenr-app"
success "Scripts removed"

echo ""
echo -e "${GREEN}  ✓ Screenr uninstalled.${NC}"
echo ""
echo "  Your config at ~/.config/screenr/ was kept."
echo "  Remove it manually if you want a full clean:"
echo "  rm -rf ~/.config/screenr/"
echo ""
