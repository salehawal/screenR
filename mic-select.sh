#!/usr/bin/env bash
# =============================================================================
# Mic Selector — lists real microphones via pactl, saves choice to config
# =============================================================================

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/screenr"
CONFIG_FILE="$CONFIG_DIR/config"

mkdir -p "$CONFIG_DIR"

# --- Load current config to know selected mic ---------------------------------
AUDIO_SOURCE="default"
[[ -f "$CONFIG_FILE" ]] && source "$CONFIG_FILE"

# --- Get list of real input sources (exclude monitors) -----------------------
declare -a SOURCE_NAMES
declare -a SOURCE_LABELS

# Add system default as first option
SOURCE_NAMES+=("default")
SOURCE_LABELS+=("System Default (recommended)")

# Parse pactl output for real microphone sources
while IFS= read -r line; do
    # Lines look like: "  Name: alsa_input.pci-0000..."
    if [[ "$line" =~ ^[[:space:]]*Name:[[:space:]]+(.*) ]]; then
        current_name="${BASH_REMATCH[1]}"
    fi
    if [[ "$line" =~ ^[[:space:]]*Description:[[:space:]]+(.*) ]]; then
        current_desc="${BASH_REMATCH[1]}"
        # Only include real inputs, exclude monitor sources
        if [[ "$current_name" != *".monitor"* ]] && \
           [[ "$current_name" == *"input"* || "$current_name" == *"mic"* || \
              "$current_desc" =~ [Mm]ic|[Hh]eadset|[Ii]nput|[Cc]apture|[Ww]ebcam|[Uu]SB ]]; then
            SOURCE_NAMES+=("$current_name")
            SOURCE_LABELS+=("$current_desc")
        fi
    fi
done < <(pactl list sources 2>/dev/null)

# --- Build zenity radio list --------------------------------------------------
# Format: TRUE/FALSE  NAME  LABEL
zenity_args=()
for i in "${!SOURCE_NAMES[@]}"; do
    if [[ "${SOURCE_NAMES[$i]}" == "$AUDIO_SOURCE" ]]; then
        zenity_args+=("TRUE")
    else
        zenity_args+=("FALSE")
    fi
    zenity_args+=("${SOURCE_NAMES[$i]}")
    zenity_args+=("${SOURCE_LABELS[$i]}")
done

# --- Show picker --------------------------------------------------------------
chosen=$(zenity \
    --list \
    --radiolist \
    --title="Select Microphone" \
    --text="Choose microphone for screen recording:" \
    --column="Select" \
    --column="Source" \
    --column="Device" \
    --hide-column=2 \
    --width=500 \
    --height=350 \
    "${zenity_args[@]}" 2>/dev/null)

# User cancelled
[[ -z "$chosen" ]] && exit 0

# --- Save to config -----------------------------------------------------------
# Preserve other config values, update AUDIO_SOURCE
if [[ -f "$CONFIG_FILE" ]]; then
    # Remove existing AUDIO_SOURCE line
    tmp=$(grep -v "^AUDIO_SOURCE=" "$CONFIG_FILE")
    echo "$tmp" > "$CONFIG_FILE"
fi

echo "AUDIO_SOURCE=\"$chosen\"" >> "$CONFIG_FILE"

# Find display label for notification
chosen_label="$chosen"
for i in "${!SOURCE_NAMES[@]}"; do
    if [[ "${SOURCE_NAMES[$i]}" == "$chosen" ]]; then
        chosen_label="${SOURCE_LABELS[$i]}"
        break
    fi
done

notify-send -a "Screenr" -i "audio-input-microphone" \
    "Microphone Updated" "$chosen_label"
