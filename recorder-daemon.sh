#!/usr/bin/env bash
# =============================================================================
# Screenr — Recorder Daemon
# Uses gpu-screen-recorder (flatpak) for capture + ffmpeg for audio cleanup
# =============================================================================

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/screenr"
CONFIG_FILE="$CONFIG_DIR/config"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/screenr"
RECORDING_FLAG="$RUNTIME_DIR/recording-active"
RECORDING_PID_FILE="$RUNTIME_DIR/gsr.pid"
POST_PROCESSING_FLAG="$RUNTIME_DIR/post-processing"
LOG_FILE="$RUNTIME_DIR/daemon.log"

mkdir -p "$RUNTIME_DIR"

load_config() {
    VIDEO_DIR="$HOME/Videos"
    AUDIO_SOURCE="default"
    AUDIO_PRESET="normal"
    [[ -f "$CONFIG_FILE" ]] && source "$CONFIG_FILE"
}

log() { echo "[$(date '+%H:%M:%S')] $*" >> "$LOG_FILE"; }

notify() {
    notify-send -a "Screenr" -i "${2:-media-record}" "$1" "${3:-}" 2>/dev/null || true
}

get_audio_source() {
    if [[ "$AUDIO_SOURCE" == "default" ]]; then
        pactl get-default-source 2>/dev/null || echo ""
    else
        echo "$AUDIO_SOURCE"
    fi
}

# =============================================================================
# Post-process audio: noise reduction, compression, loudness normalization
# Then replace the original file with the processed version
# =============================================================================
post_process_audio() {
    local input_file="$1"
    local gain="${2:-normal}"
    local anc="${3:-normal}"

    if [[ ! -f "$input_file" ]]; then
        log "Post-process: file not found: $input_file"
        return 1
    fi

    # Select filter parameters from gain and anc values
    local nf I_val
    case "$anc" in
        high) nf="-10" ;;
        *)    nf="-25" ;;
    esac
    case "$gain" in
        high) I_val="-14" ;;
        *)    I_val="-23" ;;
    esac

    local temp_file="${input_file%.mp4}_processed.mp4"

    log "Post-processing audio (gain=$gain anc=$anc): $input_file → $temp_file"
    notify "Processing Audio" "Gain=$gain, ANC=$anc..." "audio-x-generic"

    if ffmpeg -y -i "$input_file" \
        -filter:a "afftdn=nf=$nf,acompressor=threshold=-20dB:ratio=4:attack=5:release=50,loudnorm=I=$I_val:TP=0:LRA=11" \
        -c:v copy -c:a libopus \
        "$temp_file" >> "$LOG_FILE" 2>&1; then

        # Success — atomically replace original with processed version
        if mv -f "$temp_file" "$input_file"; then
            log "Post-process complete: $input_file (replaced original)"
            notify "Recording Ready" "$(basename "$input_file")" "media-record"
        else
            log "Post-process: failed to rename $temp_file"
            notify "Recording Saved" "$(basename "$input_file") (audio unprocessed)" "media-record"
        fi
    else
        # ffmpeg failed — clean up temp file, keep original
        rm -f "$temp_file"
        log "Post-process: ffmpeg failed, keeping original"
        notify "Recording Saved" "$(basename "$input_file") (audio unprocessed)" "media-record"
    fi

    rm -f "$POST_PROCESSING_FLAG"
}

# =============================================================================
# Start recording via gpu-screen-recorder (flatpak)
# =============================================================================
start_recording() {
    load_config

    if [[ -f "$RECORDING_FLAG" ]]; then
        log "Already recording, ignoring start"
        return
    fi

    if [[ -f "$POST_PROCESSING_FLAG" ]]; then
        log "Post-processing in progress, ignoring start"
        return
    fi

    mkdir -p "$VIDEO_DIR"

    local timestamp
    timestamp=$(date '+%Y%m%d_%H%M%S')
    local output_file="$VIDEO_DIR/rec_${timestamp}.mp4"

    local audio_src
    audio_src=$(get_audio_source)

    log "Starting gpu-screen-recorder: audio=$audio_src → $output_file"

    # Launch gpu-screen-recorder via flatpak
    flatpak run --command=gpu-screen-recorder \
        com.dec05eba.gpu_screen_recorder \
        -w screen \
        -f 30 \
        -a "$audio_src" \
        -o "$output_file" >> "$LOG_FILE" 2>&1 &

    local gsr_pid=$!
    echo "$gsr_pid" > "$RECORDING_PID_FILE"

    # Quick check — if gpu-screen-recorder died immediately
    sleep 1
    if ! kill -0 "$gsr_pid" 2>/dev/null; then
        log "ERROR: gpu-screen-recorder failed to start"
        notify "Recording Failed" "gpu-screen-recorder crashed. Check logs." "dialog-error"
        rm -f "$RECORDING_PID_FILE"
        return 1
    fi

    echo "$output_file" > "$RECORDING_FLAG"
    notify "Recording Started" "$(basename "$output_file")" "media-record"
    log "Recording started (PID: $gsr_pid) → $output_file"
}

# =============================================================================
# Stop recording, then post-process audio in background
# =============================================================================
stop_recording() {
    if [[ -f "$POST_PROCESSING_FLAG" ]]; then
        log "Post-processing in progress, ignoring stop"
        return
    fi

    if [[ ! -f "$RECORDING_FLAG" ]]; then
        log "Not recording, ignoring stop"
        return
    fi

    local output_file
    output_file=$(cat "$RECORDING_FLAG")

    # Stop gpu-screen-recorder — SIGINT finalizes the file
    if [[ -f "$RECORDING_PID_FILE" ]]; then
        local gsr_pid
        gsr_pid=$(cat "$RECORDING_PID_FILE")
        if kill -0 "$gsr_pid" 2>/dev/null; then
            log "Stopping gpu-screen-recorder (PID: $gsr_pid)"
            kill -SIGINT "$gsr_pid" 2>/dev/null || true

            # Wait up to 5s for graceful shutdown
            local waited=0
            while kill -0 "$gsr_pid" 2>/dev/null && (( waited < 10 )); do
                sleep 0.5
                (( waited++ ))
            done

            # Force kill if still alive
            if kill -0 "$gsr_pid" 2>/dev/null; then
                log "Force-killing gpu-screen-recorder"
                kill -9 "$gsr_pid" 2>/dev/null || true
            fi
        fi
        rm -f "$RECORDING_PID_FILE"
    fi

    rm -f "$RECORDING_FLAG"

    log "Recording stopped → $output_file"

    # Ask user how to process the audio
    if [[ -f "$output_file" ]]; then
        local result
        result=$(zenity --forms \
            --title="Screenr — Audio Enhancement" \
            --text="Recording saved. Choose audio settings:\nCancel = keep original (no processing)" \
            --width=400 --height=200 \
            --add-combo="Gain (loudness)" --combo-values="normal|high" \
            --add-combo="ANC (noise suppression)" --combo-values="normal|high" \
            2>/dev/null)

        if [[ -n "$result" ]]; then
            local gain anc
            gain=$(echo "$result" | cut -d '|' -f1)
            anc=$(echo "$result" | cut -d '|' -f2)

            # Default to normal if empty
            [[ -z "$gain" ]] && gain="normal"
            [[ -z "$anc" ]] && anc="normal"

            touch "$POST_PROCESSING_FLAG"
            post_process_audio "$output_file" "$gain" "$anc" &
        else
            notify "Recording Saved" "$(basename "$output_file")" "media-record"
        fi
    fi
}

toggle_recording() {
    if [[ -f "$RECORDING_FLAG" ]]; then
        stop_recording
    else
        start_recording
    fi
}

case "${1:-}" in
    start)   start_recording ;;
    stop)    stop_recording ;;
    toggle)  toggle_recording ;;
    status)
        if [[ -f "$POST_PROCESSING_FLAG" ]]; then
            echo "POST-PROCESSING"
        elif [[ -f "$RECORDING_FLAG" ]]; then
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
