# ⏺ Screenr

A lightweight screen recorder and screenshot tool for **Ubuntu with GNOME on Wayland**.
Press a hotkey to start recording — a pulsing red dot appears in your top bar. Press it again to stop.
Recordings are automatically post-processed with noise reduction and loudness normalization.
No GUI app to open. No complicated setup. Just hotkeys that work.

---

## Features

- 🔴 **Red dot indicator** in the GNOME top bar while recording is active
- 🎥 **Full-screen recording** to MP4 with audio (via gpu-screen-recorder)
- 🔊 **Auto audio cleanup** — noise reduction, compression, and loudness normalization
- 📸 **Screenshots** saved instantly to ~/Pictures
- 🎙️ **Mic selector** — pick any input device or use system default
- ⌨️ **Global hotkeys** that work from anywhere on your desktop
- 🔔 **Notifications** on start, stop, and screenshot

---

## Prerequisites

- **Ubuntu 22.04+** with GNOME desktop on Wayland
- **Flatpak** (for gpu-screen-recorder)
- Internet connection (for installing dependencies)

The installer handles all other dependencies automatically.

---

## Install

One command. No clone needed:

```bash
curl -fsSL https://raw.githubusercontent.com/salehawal/screenR/main/install.sh | sh
```

Or install from a local copy of the project:

```bash
chmod +x install.sh
./install.sh
```

The installer will:
1. Install system packages (`ffmpeg`, `grim`, `sxhkd`, `zenity`, `libnotify-bin`, `pulseaudio-utils`, `flatpak`)
2. Install **gpu-screen-recorder** from Flathub (if not already installed)
3. Copy scripts to `~/.local/share/screenr/`
4. Install the GNOME Shell extension (red dot indicator)
5. Register hotkeys via GNOME Settings + sxhkd
6. Write a default config to `~/.config/screenr/config`
7. Start sxhkd immediately (hotkeys work right away)

When you install with `curl`, the installer downloads the app files from GitHub first.
It needs `curl` and an internet connection.

**After install: log out and back in** to activate the red dot indicator.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Super + Alt + R` | Start / stop recording (toggle) |
| `Super + Alt + S` | Take a screenshot |
| `Super + Alt + M` | Open microphone selector |

### How to change keyboard shortcuts

**Option A: Edit the sxhkd config (recommended)**

```bash
nano ~/.config/sxhkd/sxhkdrc-screenr
```

Change the key combinations, then restart sxhkd:

```bash
pkill -f "sxhkd -c.*screenr"
sxhkd -c ~/.config/sxhkd/sxhkdrc-screenr &
```

**Option B: GNOME Settings**

1. Open **Settings → Keyboard → Keyboard Shortcuts → Custom Shortcuts**
2. Find the Screenr entries and edit the key combinations

---

## Usage

### Recording

1. Press `Super + Alt + R` to start
   - A notification shows which mic is active
   - A pulsing 🔴 red dot appears in the top-right of your screen
2. Press `Super + Alt + R` again to stop
   - The red dot disappears
   - Audio is automatically cleaned up (noise reduction + normalization)
   - A notification confirms the file was saved

Recordings are saved to:
```
~/Videos/rec_YYYYMMDD_HHMMSS.mp4
```

### Audio Post-Processing

When you stop recording, the audio is automatically:
1. **Denoised** — removes background noise (afftdn filter)
2. **Compressed** — evens out volume levels (dynamic range compression)
3. **Normalized** — targets -23 LUFS loudness (EBU R128 standard)

The video track is copied without re-encoding, so there's no quality loss.

### Screenshots

Press `Super + Alt + S` at any time.
A notification confirms the save. No interaction needed.

Screenshots are saved to:
```
~/Pictures/screenshot_YYYY-MM-DD_HH-MM-SS.png
```

### Changing the microphone

Press `Super + Alt + M` to open the mic selector.
Choose from any detected input device, or leave it on **System Default**.
Your choice is saved and used for all future recordings.

---

## Terminal Commands

All hotkeys have equivalent terminal commands:

```bash
screenr-record toggle      # start or stop recording
screenr-record start       # start recording
screenr-record stop        # stop recording
screenr-record status      # print RECORDING, POST-PROCESSING, or IDLE

screenr-screenshot         # take a screenshot
screenr-mic-select         # open mic picker
```

---

## Configuration

The config file lives at `~/.config/screenr/config`:

```bash
VIDEO_DIR="$HOME/Videos"       # where recordings are saved
PICTURE_DIR="$HOME/Pictures"   # where screenshots are saved
AUDIO_SOURCE="default"         # "default" or a pactl source name
```

To see available audio source names:
```bash
pactl list sources short
```

Copy the name from the second column and paste it as `AUDIO_SOURCE`.

---

## Logs

If something isn't working, check the log:

```bash
cat $XDG_RUNTIME_DIR/screenr/daemon.log
```

---

## Uninstall

From the project folder:

```bash
./uninstall.sh
```

This removes:
- The GNOME extension
- All registered hotkeys
- Scripts in `~/.local/share/screenr/`
- CLI symlinks in `~/.local/bin/`
- sxhkd config and autostart entry

Your config at `~/.config/screenr/` is kept. Remove it manually if you want:
```bash
rm -rf ~/.config/screenr/
```

Then log out and back in.

---

## Manual Removal

If you no longer have the project folder:

### 1. Remove the GNOME extension
```bash
gnome-extensions disable screenr@screenr 2>/dev/null
rm -rf ~/.local/share/gnome-shell/extensions/screenr@screenr/
```

### 2. Remove scripts and CLI commands
```bash
rm -rf ~/.local/share/screenr/
rm -f ~/.local/bin/screenr-record
rm -f ~/.local/bin/screenr-screenshot
rm -f ~/.local/bin/screenr-mic-select
```

### 3. Remove config and runtime files
```bash
rm -rf ~/.config/screenr/
rm -rf $XDG_RUNTIME_DIR/screenr/
```

### 4. Remove hotkeys
```bash
# Stop sxhkd
pkill -f "sxhkd -c.*screenr"
rm -f ~/.config/sxhkd/sxhkdrc-screenr
rm -f ~/.config/autostart/screenr-sxhkd.desktop

# Remove GNOME keybindings
BASE="org.gnome.settings-daemon.plugins.media-keys"
CPATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"
for slot in screenr-toggle screenr-screenshot screenr-mic; do
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" name
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" command
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" binding
done
gsettings set $BASE custom-keybindings "[]"
```

### 5. Log out and back in

---

## Troubleshooting

**Red dot not appearing after install**
Log out and back in. Or try:
```bash
gnome-extensions enable screenr@screenr
gnome-extensions list --enabled | grep screenr
```

**Recording fails or produces no file**
Check the log:
```bash
cat $XDG_RUNTIME_DIR/screenr/daemon.log
```
Verify gpu-screen-recorder is installed:
```bash
flatpak list | grep gpu-screen-recorder
```

**Hotkeys not responding**
Check that sxhkd is running:
```bash
pgrep -a sxhkd
```
Restart it if needed:
```bash
sxhkd -c ~/.config/sxhkd/sxhkdrc-screenr &
```

**No microphones appear in the selector**
Make sure PipeWire or PulseAudio is running:
```bash
pactl info
```

**Audio missing from recording**
Run mic selector (`Super+Alt+M`) and explicitly pick a device rather than using System Default.

---

## File Locations

| Path | What it is |
|---|---|
| `~/.config/screenr/config` | Your settings |
| `~/.local/share/screenr/` | Installed scripts |
| `~/.local/share/gnome-shell/extensions/screenr@screenr/` | GNOME extension |
| `~/.local/bin/screenr-*` | CLI command symlinks |
| `~/.config/sxhkd/sxhkdrc-screenr` | Hotkey definitions |
| `~/.config/autostart/screenr-sxhkd.desktop` | sxhkd autostart |
| `~/Videos/` | Saved recordings |
| `~/Pictures/` | Saved screenshots |
| `$XDG_RUNTIME_DIR/screenr/` | Runtime state and logs |
