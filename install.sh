#!/bin/sh
# =============================================================================
# Screenr — Installer
#
# One-line install:
#   curl -fsSL https://raw.githubusercontent.com/salehawal/screenR/main/install.sh | sh
#
# Also works from a local checkout:  ./install.sh
# =============================================================================
set -eu

REPO_BASE="${SCREENR_REPO_BASE:-https://raw.githubusercontent.com/salehawal/screenR/main}"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/screenr"
INSTALL_DIR="$HOME/.local/share/screenr"
EXTENSION_DIR="$HOME/.local/share/gnome-shell/extensions/screenr@screenr"
AUTOSTART_DIR="$HOME/.config/autostart"
SXHKD_CONFIG="$HOME/.config/sxhkd/sxhkdrc-screenr"

info()    { printf '\033[0;34m[INFO]\033[0m  %s\n' "$*"; }
success() { printf '\033[0;32m[OK]\033[0m    %s\n' "$*"; }
warn()    { printf '\033[1;33m[WARN]\033[0m  %s\n' "$*"; }
error()   { printf '\033[0;31m[ERROR]\033[0m %s\n' "$*"; }

printf '\n\033[0;31m  ⏺  Screenr — Installer\033[0m\n'
printf '  ──────────────────────────────────\n\n'

# =============================================================================
# 0. Locate source files (local checkout or download from GitHub)
# =============================================================================
SRC_DIR=""

if [ -n "${0:-}" ] && [ -f "$0" ]; then
    CAND_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
    if [ -f "$CAND_DIR/screenr-app.py" ] && [ -f "$CAND_DIR/recorder-daemon.sh" ]; then
        SRC_DIR="$CAND_DIR"
    fi
fi

if [ -z "$SRC_DIR" ]; then
    info "Downloading app files from GitHub..."
    if ! command -v curl >/dev/null 2>&1; then
        error "curl is required to install from the internet"
        exit 1
    fi
    SRC_DIR=$(mktemp -d)
    trap 'rm -rf "$SRC_DIR"' EXIT INT TERM
    mkdir -p "$SRC_DIR/gnome-extension/screenr@screenr"
    for f in recorder-daemon.sh screenshot.sh mic-select.sh screenr-app.py config \
             gnome-extension/screenr@screenr/extension.js \
             gnome-extension/screenr@screenr/metadata.json; do
        if ! curl -fsSL "$REPO_BASE/$f" -o "$SRC_DIR/$f"; then
            error "Failed to download $f from $REPO_BASE"
            exit 1
        fi
    done
    success "App files downloaded"
fi

# Make scripts executable
chmod +x "$SRC_DIR"/*.sh 2>/dev/null || true

# =============================================================================
# 1. Install dependencies
# =============================================================================
info "Installing dependencies..."

# Commands the app needs, and the Debian/Ubuntu package that provides each one.
pkg_for_cmd() {
    case "$1" in
        grim)        echo "grim" ;;
        ffmpeg)      echo "ffmpeg" ;;
        notify-send) echo "libnotify-bin" ;;
        zenity)      echo "zenity" ;;
        pactl)       echo "pulseaudio-utils" ;;
        sxhkd)       echo "sxhkd" ;;
        flatpak)     echo "flatpak" ;;
        *)           echo "$1" ;;
    esac
}

# Second package name to try when the first one is not in the repositories.
fallback_pkg_for_cmd() {
    case "$1" in
        pactl) echo "pipewire-pulse" ;;
        *)     echo "" ;;
    esac
}

apt_install() {
    if [ "$(id -u)" -eq 0 ]; then
        apt-get install -y "$@" < /dev/null
    else
        sudo apt-get install -y "$@" < /dev/null
    fi
}

apt_update() {
    if [ "$(id -u)" -eq 0 ]; then
        apt-get update < /dev/null
    else
        sudo apt-get update < /dev/null
    fi
}

NEED_CMDS="ffmpeg grim notify-send zenity pactl sxhkd flatpak"
MISSING_CMDS=""
MISSING_PKGS=""

for cmd in $NEED_CMDS; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        MISSING_CMDS="$MISSING_CMDS $cmd"
        MISSING_PKGS="$MISSING_PKGS $(pkg_for_cmd "$cmd")"
    fi
done

if [ -n "$MISSING_PKGS" ]; then
    info "Installing:$MISSING_PKGS"
    if ! apt_install $MISSING_PKGS; then
        warn "First install attempt failed — updating package lists and retrying"
        apt_update || true
        # Retry one package at a time so one bad package does not block the rest.
        for pkg in $MISSING_PKGS; do
            apt_install "$pkg" || warn "Could not install $pkg"
        done
    fi
else
    success "All dependencies already installed"
fi

# Try a fallback package for each command that is still missing.
for cmd in $MISSING_CMDS; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        fb=$(fallback_pkg_for_cmd "$cmd")
        if [ -n "$fb" ]; then
            info "Trying $fb to provide $cmd..."
            apt_install "$fb" || warn "Could not install $fb"
        fi
    fi
done

# Verify tools are usable. Report what is missing, but do not stop the install.
MISSING_AFTER=""
for cmd in $NEED_CMDS; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        MISSING_AFTER="$MISSING_AFTER $cmd"
    fi
done

if [ -n "$MISSING_AFTER" ]; then
    for cmd in $MISSING_AFTER; do
        warn "'$cmd' is still missing. Try: sudo apt-get install $(pkg_for_cmd "$cmd")"
    done
    warn "Installation continues, but features that need these tools will not work."
else
    success "Dependencies verified"
fi

# =============================================================================
# 2. Install gpu-screen-recorder flatpak
# =============================================================================
info "Checking gpu-screen-recorder flatpak..."

if ! flatpak list --app 2>/dev/null | grep -q "com.dec05eba.gpu_screen_recorder"; then
    info "Installing gpu-screen-recorder from Flathub..."
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo >/dev/null 2>&1 || true
    if flatpak install -y flathub com.dec05eba.gpu_screen_recorder < /dev/null; then
        success "gpu-screen-recorder installed"
    else
        warn "Could not install gpu-screen-recorder — install it manually from Flathub"
    fi
else
    success "gpu-screen-recorder already installed"
fi

# =============================================================================
# 3. Install scripts
# =============================================================================
info "Installing scripts to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"

cp "$SRC_DIR/recorder-daemon.sh" "$INSTALL_DIR/"
cp "$SRC_DIR/screenshot.sh"      "$INSTALL_DIR/"
cp "$SRC_DIR/mic-select.sh"      "$INSTALL_DIR/"
cp "$SRC_DIR/screenr-app.py"     "$INSTALL_DIR/"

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
if [ ! -f "$CONFIG_DIR/config" ]; then
    cp "$SRC_DIR/config" "$CONFIG_DIR/config"
    success "Default config written to $CONFIG_DIR/config"
else
    success "Existing config kept at $CONFIG_DIR/config"
fi

# =============================================================================
# 5. Install GNOME Shell extension (red dot indicator)
# =============================================================================
info "Installing GNOME Shell extension..."
mkdir -p "$EXTENSION_DIR"
cp "$SRC_DIR/gnome-extension/screenr@screenr/metadata.json" "$EXTENSION_DIR/"
cp "$SRC_DIR/gnome-extension/screenr@screenr/extension.js"  "$EXTENSION_DIR/"
success "Extension files installed to $EXTENSION_DIR"

if command -v gnome-extensions >/dev/null 2>&1; then
    if gnome-extensions enable screenr@screenr 2>/dev/null; then
        success "GNOME extension enabled"
    else
        warn "Could not auto-enable extension — enable manually in Extensions app"
    fi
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

# Add the Screenr entries to the existing list. Keep every other binding.
if command -v python3 >/dev/null 2>&1; then
    CUR_BINDINGS=$(gsettings get "$BASE" custom-keybindings)
    NEW_BINDINGS=$(python3 -c '
import ast, sys
raw = sys.argv[1].strip()
try:
    items = [str(i) for i in ast.literal_eval(raw)]
except Exception:
    items = []
for path in sys.argv[2:]:
    if path not in items:
        items.append(path)
print("[" + ", ".join("'" + i + "'" for i in items) + "]")
' "$CUR_BINDINGS" \
        "${CUSTOM_PATH}/screenr-toggle/" \
        "${CUSTOM_PATH}/screenr-screenshot/" \
        "${CUSTOM_PATH}/screenr-mic/")
    gsettings set "$BASE" custom-keybindings "$NEW_BINDINGS"
    success "GNOME keybindings registered (existing bindings kept)"
else
    warn "python3 not found — add the Screenr keybindings manually"
fi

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
nohup sxhkd -c "$SXHKD_CONFIG" >/dev/null 2>&1 &
success "sxhkd started — hotkeys active now"

# =============================================================================
# 9. Summary
# =============================================================================
printf '\n\033[0;32m  ✓ Installation complete!\033[0m\n\n'
printf '  ┌─────────────────────────────────────────┐\n'
printf '  │  Hotkeys                                │\n'
printf '  │  Super+Alt+R   Toggle recording         │\n'
printf '  │  Super+Alt+S   Screenshot               │\n'
printf '  │  Super+Alt+M   Change microphone        │\n'
printf '  ├─────────────────────────────────────────┤\n'
printf '  │  Files saved to                         │\n'
printf '  │  ~/Videos    ← recordings               │\n'
printf '  │  ~/Pictures  ← screenshots              │\n'
printf '  ├─────────────────────────────────────────┤\n'
printf '  │  Config: %s/config\n' "$CONFIG_DIR"
printf '  └─────────────────────────────────────────┘\n\n'
printf '\033[1;33m  ⚠  Log out and back in to activate the red dot indicator.\033[0m\n'
printf '\033[1;33m     Hotkeys are active right now via sxhkd.\033[0m\n\n'
