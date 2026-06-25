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

# =============================================================================
# 1. Install dependencies
# =============================================================================
info "Installing dependencies..."

MISSING=()
for pkg in wf-recorder grim libnotify-bin zenity; do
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

# Verify wf-recorder and grim are usable
for cmd in wf-recorder grim notify-send zenity pactl; do
    if ! command -v "$cmd" &>/dev/null; then
        error "$cmd not found after install — please install it manually"
        exit 1
    fi
done
success "Dependencies verified"

# =============================================================================
# 2. Install scripts
# =============================================================================
info "Installing scripts to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"

cp "$SCRIPT_DIR/recorder-daemon.sh" "$INSTALL_DIR/"
cp "$SCRIPT_DIR/screenshot.sh"      "$INSTALL_DIR/"
cp "$SCRIPT_DIR/mic-select.sh"      "$INSTALL_DIR/"

chmod +x "$INSTALL_DIR/recorder-daemon.sh"
chmod +x "$INSTALL_DIR/screenshot.sh"
chmod +x "$INSTALL_DIR/mic-select.sh"

# Symlinks in ~/.local/bin for easy terminal access
mkdir -p "$HOME/.local/bin"
ln -sf "$INSTALL_DIR/recorder-daemon.sh" "$HOME/.local/bin/screenr-record"
ln -sf "$INSTALL_DIR/screenshot.sh"      "$HOME/.local/bin/screenr-screenshot"
ln -sf "$INSTALL_DIR/mic-select.sh"      "$HOME/.local/bin/screenr-mic-select"

success "Scripts installed"

# =============================================================================
# 3. Write default config (don't overwrite existing)
# =============================================================================
mkdir -p "$CONFIG_DIR"
if [[ ! -f "$CONFIG_DIR/config" ]]; then
    cp "$SCRIPT_DIR/config" "$CONFIG_DIR/config"
    success "Default config written to $CONFIG_DIR/config"
else
    success "Existing config kept at $CONFIG_DIR/config"
fi

# =============================================================================
# 4. Install GNOME Shell extension
# =============================================================================
info "Installing GNOME Shell extension..."
mkdir -p "$EXTENSION_DIR"
cp "$SCRIPT_DIR/gnome-extension/screenr@screenr/metadata.json" "$EXTENSION_DIR/"
cp "$SCRIPT_DIR/gnome-extension/screenr@screenr/extension.js"  "$EXTENSION_DIR/"
success "Extension files installed to $EXTENSION_DIR"

# Enable extension
if command -v gnome-extensions &>/dev/null; then
    gnome-extensions enable screenr@screenr 2>/dev/null && \
        success "GNOME extension enabled" || \
        warn "Could not auto-enable extension — enable manually in Extensions app"
else
    warn "gnome-extensions tool not found — enable the extension manually"
fi

# =============================================================================
# 5. Register GNOME custom keybindings
# =============================================================================
info "Registering hotkeys via GNOME custom keybindings..."

BASE="org.gnome.settings-daemon.plugins.media-keys"
CUSTOM_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"

# Get current custom keybindings list
CURRENT=$(gsettings get $BASE custom-keybindings 2>/dev/null || echo "@as []")

# Helper: add a keybinding slot if not already present
add_keybinding() {
    local slot_name="$1"
    local binding_name="$2"
    local command="$3"
    local key="$4"
    local slot_path="$CUSTOM_PATH/$slot_name/"

    gsettings set "${BASE}.custom-keybinding:$slot_path" name    "$binding_name"
    gsettings set "${BASE}.custom-keybinding:$slot_path" command  "$command"
    gsettings set "${BASE}.custom-keybinding:$slot_path" binding  "$key"

    echo "$slot_path"
}

# Build list of slot paths
SLOTS=()
SLOTS+=( "$(add_keybinding \
    "screenr-toggle" \
    "Toggle Screen Recording" \
    "$INSTALL_DIR/recorder-daemon.sh toggle" \
    "<Super><Alt>r")" )

SLOTS+=( "$(add_keybinding \
    "screenr-screenshot" \
    "Take Screenshot" \
    "$INSTALL_DIR/screenshot.sh" \
    "<Super><Alt>s")" )

SLOTS+=( "$(add_keybinding \
    "screenr-mic" \
    "Select Microphone" \
    "$INSTALL_DIR/mic-select.sh" \
    "<Super><Alt>m")" )

# Merge new slots into existing list
# Parse existing list, remove our slots if already there, add them back
EXISTING=$(gsettings get $BASE custom-keybindings 2>/dev/null | \
    tr -d "[]'" | tr ',' '\n' | \
    grep -v "screenr" | \
    grep -v "^[[:space:]]*$" | \
    sed "s|/||g" | \
    awk '{print $1}')

MERGED_LIST="["
for existing in $EXISTING; do
    MERGED_LIST+="'${existing}',"
done
for slot in "${SLOTS[@]}"; do
    MERGED_LIST+="'$slot',"
done
# Remove trailing comma and close
MERGED_LIST="${MERGED_LIST%,}]"

gsettings set $BASE custom-keybindings "$MERGED_LIST"
success "Hotkeys registered:"
echo "         Super+Alt+R → Toggle recording"
echo "         Super+Alt+S → Screenshot"
echo "         Super+Alt+M → Select microphone"

# =============================================================================
# 6. Summary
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
echo -e "${YELLOW}  ⚠  Log out and back in (or run: gnome-shell --replace &)${NC}"
echo -e "${YELLOW}     to activate the red dot indicator extension.${NC}"
echo ""
