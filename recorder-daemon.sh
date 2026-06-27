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
# POST_PROCESSING_FLAG contains "PID:filepath" so we can check liveness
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

get_audio_source() {
    if [[ "$AUDIO_SOURCE" == "default" ]]; then
        pactl get-default-source 2>/dev/null || echo ""
    else
        echo "$AUDIO_SOURCE"
    fi
}

# =============================================================================
# Check if post-processing is genuinely running.
# The flag file contains "PID:filepath".
# Returns 0 (true) if a live process owns it, 1 (false) if stale.
# Cleans up the stale flag automatically.
# =============================================================================
is_post_processing() {
    [[ -f "$POST_PROCESSING_FLAG" ]] || return 1

    local content pid
    content=$(cat "$POST_PROCESSING_FLAG" 2>/dev/null) || { rm -f "$POST_PROCESSING_FLAG"; return 1; }
    pid="${content%%:*}"

    # Valid PID and process is alive → genuinely processing
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        return 0
    fi

    # Stale flag — process is gone, clean up
    log "Clearing stale POST_PROCESSING_FLAG (pid=$pid was not running)"
    rm -f "$POST_PROCESSING_FLAG"
    return 1
}

# =============================================================================
# Kill any running gpu-screen-recorder or ffmpeg post-processing processes
# and wipe all runtime flags. Safe to call at any time.
# =============================================================================
kill_all_recording_processes() {
    # Kill ffmpeg post-processing if running
    if [[ -f "$POST_PROCESSING_FLAG" ]]; then
        local content pid
        content=$(cat "$POST_PROCESSING_FLAG" 2>/dev/null) || true
        pid="${content%%:*}"
        if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
            log "Killing post-processing ffmpeg (PID: $pid)"
            kill -TERM "$pid" 2>/dev/null || true
            local w=0
            while kill -0 "$pid" 2>/dev/null && (( w < 6 )); do sleep 0.5; (( w++ )); done
            kill -9 "$pid" 2>/dev/null || true
        fi
        rm -f "$POST_PROCESSING_FLAG"
    fi

    # Kill gpu-screen-recorder via saved PID
    if [[ -f "$RECORDING_PID_FILE" ]]; then
        local gsr_pid
        gsr_pid=$(cat "$RECORDING_PID_FILE" 2>/dev/null) || true
        if [[ "$gsr_pid" =~ ^[0-9]+$ ]] && kill -0 "$gsr_pid" 2>/dev/null; then
            log "Killing gpu-screen-recorder (PID: $gsr_pid)"
            kill -SIGINT "$gsr_pid" 2>/dev/null || true
            local w=0
            while kill -0 "$gsr_pid" 2>/dev/null && (( w < 10 )); do sleep 0.5; (( w++ )); done
            kill -9 "$gsr_pid" 2>/dev/null || true
        fi
        rm -f "$RECORDING_PID_FILE"
    fi

    # Belt-and-suspenders: kill any stray gpu-screen-recorder not tracked by PID file
    pkill -SIGINT -f "gpu-screen-recorder" 2>/dev/null || true
    sleep 0.5
    pkill -9 -f "gpu-screen-recorder" 2>/dev/null || true

    # Clean up any leftover temp files from a crashed ffmpeg run
    if [[ -n "${VIDEO_DIR:-}" ]]; then
        rm -f "$VIDEO_DIR"/.screenr_proc_*.mp4 2>/dev/null || true
    fi

    rm -f "$RECORDING_FLAG" "$RECORDING_PID_FILE"
    log "All recording processes killed and flags cleared"
}

# =============================================================================
# Post-process audio: noise reduction, compression, loudness normalization
# Then replace the original file with the processed version.
# Called in a subshell with & — writes its own PID into the flag first.
# =============================================================================
post_process_audio() {
    local input_file="$1"

    # Write our PID into the flag so is_post_processing() can check liveness
    echo "$$:$input_file" > "$POST_PROCESSING_FLAG"

    # Always clean up the flag when this subshell exits for any reason
    trap 'rm -f "$POST_PROCESSING_FLAG"' EXIT

    if [[ ! -f "$input_file" ]]; then
        log "Post-process: file not found: $input_file"
        return 1
    fi

    local filters=()

    # ── Noise Reduction (ANC) ────────────────────────────────────────────────
    if [[ "${ANC_ENABLED:-0}" == "1" ]]; then
        local raw="${ANC_LEVEL:-50}"
        local nf
        if (( raw < 0 )); then
            nf=$raw
        else
            nf=$(( -raw / 2 ))
        fi
        (( nf < -50 )) && nf=-50
        (( nf > 0   )) && nf=0
        filters+=("afftdn=nf=$nf")
        log "  ANC: enabled, slider=$raw → nf=$nf"
    fi

    # ── Compression ──────────────────────────────────────────────────────────
    if [[ "${COMP_ENABLED:-0}" == "1" ]]; then
        local comp_ratio="${COMP_RATIO:-4}"
        local comp_thresh="${COMP_THRESHOLD:--20}"
        filters+=("acompressor=threshold=${comp_thresh}dB:ratio=${comp_ratio}:attack=5:release=50")
    fi

    # ── Gain: volume amplification + loudness normalization ──────────────────
    if [[ "${GAIN_ENABLED:-0}" == "1" ]]; then
        local gain_pct="${GAIN_PERCENT:-100}"
        local vol_factor
        vol_factor=$(awk "BEGIN { printf \"%.2f\", $gain_pct / 100 }")
        filters+=("volume=$vol_factor")

        local I_val
        if (( gain_pct <= 0 )); then
            I_val="-23"
        elif (( gain_pct <= 50 )); then
            I_val="-20"
        elif (( gain_pct <= 100 )); then
            I_val="-18"
        elif (( gain_pct <= 200 )); then
            I_val="-16"
        else
            I_val="-14"
        fi
        filters+=("loudnorm=I=$I_val:TP=0:LRA=11")
        log "  Gain: enabled, volume=${vol_factor}x, loudnorm=I=$I_val"
    fi

    # ── Build and run ffmpeg ─────────────────────────────────────────────────
    local filter_str
    filter_str=$(IFS=,; echo "${filters[*]}")

    # Use a temp file in the same directory so mv is atomic (same filesystem)
    local dir
    dir=$(dirname "$input_file")
    local temp_file
    temp_file=$(mktemp "$dir/.screenr_proc_XXXXXX.mp4")

    log "Post-processing: $input_file"
    log "  ffmpeg filter: $filter_str"

    if ffmpeg -y -i "$input_file" \
        -filter:a "$filter_str" \
        -c:v copy -c:a libopus \
        -movflags +faststart \
        "$temp_file" >> "$LOG_FILE" 2>&1; then

        if mv -f "$temp_file" "$input_file"; then
            log "Post-process complete: $input_file"
        else
            rm -f "$temp_file"
            log "Post-process: mv failed, keeping original"
        fi
    else
        rm -f "$temp_file"
        log "Post-process: ffmpeg failed, keeping original"
    fi

    # trap handles POST_PROCESSING_FLAG cleanup on exit
}

# =============================================================================
# Start recording
# =============================================================================
start_recording() {
    load_config

    if [[ -f "$RECORDING_FLAG" ]]; then
        log "Already recording, ignoring start"
        return
    fi

    if is_post_processing; then
        local content
        content=$(cat "$POST_PROCESSING_FLAG" 2>/dev/null)
        log "Post-processing in progress (${content#*:}), ignoring start"
        return
    fi

    # Kill any orphaned processes from a previous session before starting fresh
    kill_all_recording_processes

    mkdir -p "$VIDEO_DIR"

    local timestamp
    timestamp=$(date '+%Y%m%d_%H%M%S')
    local output_file="$VIDEO_DIR/rec_${timestamp}.mp4"

    local gsr_args=(-w screen -f 30 -o "$output_file")

    if [[ "${MIC_ENABLED:-1}" == "1" ]]; then
        local audio_src
        audio_src=$(get_audio_source)
        gsr_args+=(-a "$audio_src")
        log "Starting gpu-screen-recorder: audio=$audio_src → $output_file"
    else
        log "Starting gpu-screen-recorder: no audio (MIC_ENABLED=0) → $output_file"
    fi

    flatpak run --command=gpu-screen-recorder \
        com.dec05eba.gpu_screen_recorder \
        "${gsr_args[@]}" >> "$LOG_FILE" 2>&1 &

    local gsr_pid=$!
    echo "$gsr_pid" > "$RECORDING_PID_FILE"

    sleep 1
    if ! kill -0 "$gsr_pid" 2>/dev/null; then
        log "ERROR: gpu-screen-recorder failed to start"
        rm -f "$RECORDING_PID_FILE"
        return 1
    fi

    echo "$output_file" > "$RECORDING_FLAG"
    log "Recording started (PID: $gsr_pid) → $output_file"
}

# =============================================================================
# Stop recording, then post-process audio in background
# =============================================================================
stop_recording() {
    if is_post_processing; then
        log "Post-processing in progress, ignoring stop"
        return
    fi

    if [[ ! -f "$RECORDING_FLAG" ]]; then
        log "Not recording, ignoring stop"
        return
    fi

    local output_file
    output_file=$(cat "$RECORDING_FLAG")

    # Kill the recorder and any orphaned processes, clear all flags
    kill_all_recording_processes

    log "Recording stopped → $output_file"

    if [[ -f "$output_file" ]]; then
        load_config

        if [[ "${MIC_ENABLED:-1}" != "1" ]]; then
            return
        fi

        local do_anc="${ANC_ENABLED:-0}"
        local do_gain="${GAIN_ENABLED:-0}"
        local do_comp="${COMP_ENABLED:-0}"

        if [[ "$do_anc" == "1" || "$do_gain" == "1" || "$do_comp" == "1" ]]; then
            # Launch post-processing in background; it writes its own PID to the flag
            post_process_audio "$output_file" &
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
    kill)    load_config; kill_all_recording_processes ;;
    status)
        if is_post_processing; then
            content=$(cat "$POST_PROCESSING_FLAG" 2>/dev/null)
            echo "POST-PROCESSING: ${content#*:}"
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
