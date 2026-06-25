#!/usr/bin/env bash
# =============================================================================
# Wayland Screenshot — full screen via grim
# =============================================================================

PICTURES_DIR="$HOME/Pictures"
mkdir -p "$PICTURES_DIR"

timestamp=$(date '+%Y-%m-%d_%H-%M-%S')
output_file="$PICTURES_DIR/screenshot_${timestamp}.png"

# grim is the native Wayland screenshot tool
if ! command -v grim &>/dev/null; then
    notify-send -a "Screenr" -i "dialog-error" \
        "Screenshot Failed" "grim is not installed. Run install.sh"
    exit 1
fi

grim "$output_file"

if [[ $? -eq 0 ]]; then
    notify-send -a "Screenr" -i "camera-photo" \
        "Screenshot Saved" "$(basename "$output_file")"
else
    notify-send -a "Screenr" -i "dialog-error" \
        "Screenshot Failed" "grim returned an error"
fi
