#!/usr/bin/env bash
# =============================================================================
# Screenr Daemon
# Handles: start/stop recording, mic selection, notifications
# =============================================================================

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/screenr"
CONFIG_FILE="$CONFIG_DIR/config"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/screenr"
PID_FILE="$RUNTIME_DIR/recorder.pid"
RECORDING_FLAG="$RUNTIME_DIR/recording-active"
RECORDING_PID_FILE="$RUNTIME_DIR/wf-recorder.pid"
LOG_FILE="$RUNTIME_DIR/daemon.log"

mkdir -p "$RUNTIME_DIR"

# --- Load config --------------------------------------------------------------
load_config() {
    # Defaults
    VIDEO_DIR="$HOME/Videos"
    AUDIO_SOURCE="default"
    VIDEO_FORMAT="mp4"

    if [[ -f "$CONFIG_FILE" ]]; then
        # shellcheck source=/dev/null
        source "$CONFIG_FILE"
    fi
}

# --- Logging ------------------------------------------------------------------
log() {
    echo "[$(date '+%H:%M:%S')] $*" >> "$LOG_FILE"
}

# --- Notifications ------------------------------------------------------------
notify() {
    local summary="$1"
    local body="${2:-}"
    local icon="${3:-media-record}"
    notify-send -a "Screenr" -i "$icon" "$summary" "$body" 2>/dev/null || true
}

# --- Get mic display name -----------------------------------------------------
get_mic_name() {
    local source="$1"
    if [[ "$source" == "default" ]]; then
        echo "System Default"
    else
        pactl list sources 2>/dev/null \
            | awk -v src="$source" '
                /^Source #/ { found=0 }
                $0 ~ "Name: " src { found=1 }
                found && /Description:/ { sub(/.*Description: /, ""); print; exit }
            ' || echo "$source"
    fi
}

# --- Start recording ----------------------------------------------------------
start_recording() {
    load_config

    if [[ -f "$RECORDING_FLAG" ]]; then
        log "Already recording, ignoring start request"
        return
    fi

    mkdir -p "$VIDEO_DIR"

    local timestamp
    timestamp=$(date '+%Y-%m-%d_%H-%M-%S')
    local output_file="$VIDEO_DIR/recording_${timestamp}.mp4"

    # Determine audio flag
    local audio_flag=""
    if [[ "$AUDIO_SOURCE" == "default" ]]; then
        # Get the default source name from PipeWire/PulseAudio
        local default_src
        default_src=$(pactl get-default-source 2>/dev/null || echo "")
        if [[ -n "$default_src" ]]; then
            audio_flag="--audio=$default_src"
        else
            audio_flag="--audio"
        fi
    else
        audio_flag="--audio=$AUDIO_SOURCE"
    fi

    local mic_name
    mic_name=$(get_mic_name "$AUDIO_SOURCE")

    log "Starting recording: $output_file (mic: $mic_name)"

    # Start wf-recorder in background
    wf-recorder \
        $audio_flag \
        --codec libx264 \
        --file "$output_file" \
        >> "$LOG_FILE" 2>&1 &

    local wf_pid=$!
    echo "$wf_pid" > "$RECORDING_PID_FILE"

    # Small delay to confirm it actually started
    sleep 0.5
    if ! kill -0 "$wf_pid" 2>/dev/null; then
        log "ERROR: wf-recorder failed to start"
        notify "Recording Failed" "Could not start wf-recorder. Check logs." "dialog-error"
        rm -f "$RECORDING_PID_FILE"
        return 1
    fi

    # Set flag file for GNOME extension to detect
    echo "$output_file" > "$RECORDING_FLAG"

    notify "Recording Started" "Mic: $mic_name" "media-record"
    log "Recording started (PID: $wf_pid)"
}

# --- Stop recording -----------------------------------------------------------
stop_recording() {
    if [[ ! -f "$RECORDING_FLAG" ]]; then
        log "Not recording, ignoring stop request"
        return
    fi

    local output_file
    output_file=$(cat "$RECORDING_FLAG" 2>/dev/null || echo "unknown")

    # Gracefully stop wf-recorder with SIGINT (it finalizes the file)
    if [[ -f "$RECORDING_PID_FILE" ]]; then
        local wf_pid
        wf_pid=$(cat "$RECORDING_PID_FILE")
        if kill -0 "$wf_pid" 2>/dev/null; then
            log "Sending SIGINT to wf-recorder (PID: $wf_pid)"
            kill -SIGINT "$wf_pid"
            # Wait for it to finish writing
            local waited=0
            while kill -0 "$wf_pid" 2>/dev/null && (( waited < 10 )); do
                sleep 0.5
                (( waited++ ))
            done
        fi
        rm -f "$RECORDING_PID_FILE"
    fi

    # Remove flag — GNOME extension will detect this and hide the dot
    rm -f "$RECORDING_FLAG"

    local filename
    filename=$(basename "$output_file")
    notify "Recording Saved" "$filename" "emblem-videos"
    log "Recording stopped → $output_file"
}

# --- Toggle recording ---------------------------------------------------------
toggle_recording() {
    if [[ -f "$RECORDING_FLAG" ]]; then
        stop_recording
    else
        start_recording
    fi
}

# --- Command dispatcher -------------------------------------------------------
case "${1:-}" in
    start)    start_recording ;;
    stop)     stop_recording ;;
    toggle)   toggle_recording ;;
    status)
        if [[ -f "$RECORDING_FLAG" ]]; then
            echo "RECORDING: $(cat "$RECORDING_FLAG")"
        else
            echo "IDLE"
        fi
        ;;
    *)
        echo "Usage: $0 {start|stop|toggle|status}"
        exit 1
        ;;
esac
