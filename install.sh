#!/usr/bin/env bash
# =============================================================================
# Screenr — Installer
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/screenr"
INSTALL_DIR="$HOME/.local/share/screenr"
EXTENSION_DIR="$HOME/.local/share/gnome-shell/extensions/screenr@screenr"
AUTOSTART_DIR="$HOME/.config/autostart"
SXHKD_CONFIG="$HOME/.config/sxhkd/sxhkdrc-screenr"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; }

echo ""
echo -e "${RED}  ⏺  Screenr — Installer${NC}"
echo "  ──────────────────────────────────"
echo ""

# Make all scripts executable
chmod +x "$SCRIPT_DIR"/*.sh 2>/dev/null || true

# =============================================================================
# 1. Install dependencies
# =============================================================================
info "Installing dependencies..."

MISSING=()
for pkg in grim libnotify-bin zenity sxhkd ffmpeg; do
    if ! dpkg -l "$pkg" &>/dev/null; then
        MISSING+=("$pkg")
    fi
done

if [[ ${#MISSING[@]} -gt 0 ]]; then
    info "Installing: ${MISSING[*]}"
    sudo apt-get install -y "${MISSING[@]}"
else
    success "All dependencies already installed"
fi

# Verify tools are usable
for cmd in ffmpeg grim notify-send zenity pactl sxhkd flatpak; do
    if ! command -v "$cmd" &>/dev/null; then
        error "$cmd not found after install — please install it manually"
        exit 1
    fi
done
success "Dependencies verified"

# =============================================================================
# 2. Install gpu-screen-recorder flatpak
# =============================================================================
info "Checking gpu-screen-recorder flatpak..."

if ! flatpak list --app 2>/dev/null | grep -q "com.dec05eba.gpu_screen_recorder"; then
    info "Installing gpu-screen-recorder from Flathub..."
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
    flatpak install -y flathub com.dec05eba.gpu_screen_recorder && \
        success "gpu-screen-recorder installed" || \
        warn "Could not install gpu-screen-recorder — install it manually from Flathub"
else
    success "gpu-screen-recorder already installed"
fi

# =============================================================================
# 3. Install scripts
# =============================================================================
info "Installing scripts to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"

cp "$SCRIPT_DIR/recorder-daemon.sh" "$INSTALL_DIR/"
cp "$SCRIPT_DIR/screenshot.sh"      "$INSTALL_DIR/"
cp "$SCRIPT_DIR/mic-select.sh"      "$INSTALL_DIR/"
cp "$SCRIPT_DIR/screenr-app.py"     "$INSTALL_DIR/"

chmod +x "$INSTALL_DIR"/*.sh "$INSTALL_DIR/screenr-app.py"

# Symlinks in ~/.local/bin for easy terminal access
mkdir -p "$HOME/.local/bin"
ln -sf "$INSTALL_DIR/recorder-daemon.sh" "$HOME/.local/bin/screenr-record"
ln -sf "$INSTALL_DIR/screenshot.sh"      "$HOME/.local/bin/screenr-screenshot"
ln -sf "$INSTALL_DIR/mic-select.sh"      "$HOME/.local/bin/screenr-mic-select"
ln -sf "$INSTALL_DIR/screenr-app.py"     "$HOME/.local/bin/screenr-app"

success "Scripts installed"

# =============================================================================
# 4. Write default config (don't overwrite existing)
# =============================================================================
mkdir -p "$CONFIG_DIR"
if [[ ! -f "$CONFIG_DIR/config" ]]; then
    cp "$SCRIPT_DIR/config" "$CONFIG_DIR/config"
    success "Default config written to $CONFIG_DIR/config"
else
    success "Existing config kept at $CONFIG_DIR/config"
fi

# =============================================================================
# 5. Install GNOME Shell extension (red dot indicator)
# =============================================================================
info "Installing GNOME Shell extension..."
mkdir -p "$EXTENSION_DIR"
cp "$SCRIPT_DIR/gnome-extension/screenr@screenr/metadata.json" "$EXTENSION_DIR/"
cp "$SCRIPT_DIR/gnome-extension/screenr@screenr/extension.js"  "$EXTENSION_DIR/"
success "Extension files installed to $EXTENSION_DIR"

if command -v gnome-extensions &>/dev/null; then
    gnome-extensions enable screenr@screenr 2>/dev/null && \
        success "GNOME extension enabled" || \
        warn "Could not auto-enable extension — enable manually in Extensions app"
else
    warn "gnome-extensions tool not found — enable the extension manually"
fi

# =============================================================================
# 6. Register GNOME custom keybindings (fallback)
# =============================================================================
info "Registering GNOME keybindings (fallback)..."

BASE="org.gnome.settings-daemon.plugins.media-keys"
CUSTOM_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"

gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-toggle/"     name    "Toggle Screen Recording"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-toggle/"     command "$INSTALL_DIR/recorder-daemon.sh toggle"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-toggle/"     binding "<Super><Alt>r"

gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-screenshot/" name    "Take Screenshot"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-screenshot/" command "$INSTALL_DIR/screenshot.sh"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-screenshot/" binding "<Super><Alt>s"

gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-mic/"        name    "Select Microphone"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-mic/"        command "$INSTALL_DIR/mic-select.sh"
gsettings set "${BASE}.custom-keybinding:${CUSTOM_PATH}/screenr-mic/"        binding "<Super><Alt>m"

gsettings set $BASE custom-keybindings "[
  '${CUSTOM_PATH}/screenr-toggle/',
  '${CUSTOM_PATH}/screenr-screenshot/',
  '${CUSTOM_PATH}/screenr-mic/'
]"
success "GNOME keybindings registered"

# =============================================================================
# 7. Setup sxhkd as primary hotkey daemon
# =============================================================================
info "Setting up sxhkd hotkey daemon..."

mkdir -p "$(dirname "$SXHKD_CONFIG")"

cat > "$SXHKD_CONFIG" << EOF
# Screenr hotkeys
# Toggle recording
super + alt + r
    $INSTALL_DIR/recorder-daemon.sh toggle

# Take screenshot
super + alt + s
    $INSTALL_DIR/screenshot.sh

# Select microphone
super + alt + m
    $INSTALL_DIR/mic-select.sh
EOF

success "sxhkd config written to $SXHKD_CONFIG"

# =============================================================================
# 8. Autostart sxhkd on login
# =============================================================================
info "Setting up sxhkd autostart..."

mkdir -p "$AUTOSTART_DIR"

cat > "$AUTOSTART_DIR/screenr-sxhkd.desktop" << EOF
[Desktop Entry]
Type=Application
Name=Screenr Hotkeys
Comment=Hotkey daemon for Screenr screen recorder
Exec=sxhkd -c $SXHKD_CONFIG
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF

success "sxhkd autostart entry created"

# Kill any existing sxhkd instance and start fresh now
pkill -f "sxhkd -c.*screenr" 2>/dev/null || true
sleep 0.3
sxhkd -c "$SXHKD_CONFIG" &
disown
success "sxhkd started — hotkeys active now"

# =============================================================================
# 9. Summary
# =============================================================================
echo ""
echo -e "${GREEN}  ✓ Installation complete!${NC}"
echo ""
echo "  ┌─────────────────────────────────────────┐"
echo "  │  Hotkeys                                │"
echo "  │  Super+Alt+R   Toggle recording         │"
echo "  │  Super+Alt+S   Screenshot               │"
echo "  │  Super+Alt+M   Change microphone        │"
echo "  ├─────────────────────────────────────────┤"
echo "  │  Files saved to                         │"
echo "  │  ~/Videos    ← recordings               │"
echo "  │  ~/Pictures  ← screenshots              │"
echo "  ├─────────────────────────────────────────┤"
echo "  │  Config: $CONFIG_DIR/config"
echo "  └─────────────────────────────────────────┘"
echo ""
echo -e "${YELLOW}  ⚠  Log out and back in to activate the red dot indicator.${NC}"
echo -e "${YELLOW}     Hotkeys are active right now via sxhkd.${NC}"
echo ""
