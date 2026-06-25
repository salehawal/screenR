# ⏺ Screenr

A lightweight screen recorder and screenshot tool for **Ubuntu with GNOME on Wayland**.  
Press a hotkey to start recording — a pulsing red dot appears in your top bar. Press it again to stop.  
No GUI app to open. No complicated setup. Just hotkeys that work.

---

## What it does

- 🔴 **Red dot indicator** in the GNOME top bar while recording is active
- 🎥 **Full-screen recording** to MP4 with audio
- 📸 **Screenshots** saved instantly to ~/Pictures
- 🎙️ **Mic selector** — pick any input device or use system default
- ⌨️ **Global hotkeys** that work from anywhere on your desktop
- 🔔 **Notifications** on start, stop, and screenshot

---

## Requirements

- Ubuntu 22.04 or newer
- GNOME desktop on Wayland
- Internet connection (for installing dependencies)

All other dependencies (`wf-recorder`, `grim`, `libnotify-bin`, `zenity`) are installed automatically.

---

## Install

Extract the archive, then run the installer:

```bash
tar -xzf screenr.tar.gz
cd screenr
chmod +x install.sh
./install.sh
```

The installer will:
1. Install required packages via `apt`
2. Copy scripts to `~/.local/share/screenr/`
3. Install the GNOME Shell extension (red dot indicator)
4. Register the three hotkeys in GNOME Settings
5. Write a default config to `~/.config/screenr/config`

**After install: log out and back in** to activate the red dot extension.

---

## Hotkeys

| Keys | Action |
|---|---|
| `Super + Alt + R` | Start / stop recording (toggle) |
| `Super + Alt + S` | Take a screenshot |
| `Super + Alt + M` | Open microphone selector |

---

## How to use

### Recording

1. Press `Super + Alt + R` to start
   - A notification appears showing which mic is active
   - A pulsing 🔴 red dot appears in the top-right of your screen
2. Press `Super + Alt + R` again to stop
   - The red dot disappears
   - A notification confirms the file was saved

Recordings are saved to:
```
~/Videos/recording_YYYY-MM-DD_HH-MM-SS.mp4
```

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

## Terminal commands

All hotkeys have equivalent terminal commands:

```bash
screenr-record toggle      # start or stop recording
screenr-record start       # start recording
screenr-record stop        # stop recording
screenr-record status      # print RECORDING or IDLE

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

## Uninstall (using the script)

From the original extracted folder:

```bash
./uninstall.sh
```

This removes:
- The GNOME extension
- All registered hotkeys
- Scripts in `~/.local/share/screenr/`
- CLI symlinks in `~/.local/bin/`

Your config at `~/.config/screenr/` is kept. Remove it manually if you want:
```bash
rm -rf ~/.config/screenr/
```

Then log out and back in.

---

## Complete manual removal

If you no longer have the original folder, or the uninstall script didn't run cleanly, remove everything by hand:

### 1. Disable and remove the GNOME extension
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

### 4. Remove GNOME keybindings
```bash
BASE="org.gnome.settings-daemon.plugins.media-keys"
CPATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"

for slot in screenr-toggle screenr-screenshot screenr-mic; do
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" name
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" command
  gsettings reset "${BASE}.custom-keybinding:${CPATH}/${slot}/" binding
done
```

Then remove the slots from the keybindings list:
```bash
# Open dconf editor and navigate to:
# /org/gnome/settings-daemon/plugins/media-keys/custom-keybindings
# Remove any entries containing "screenr"
```

Or via terminal (removes ALL custom keybindings — careful if you have others):
```bash
gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "[]"
```

### 5. Log out and back in

---

## Troubleshooting

**Red dot not appearing after install**  
Log out and back in. Or try:
```bash
gnome-extensions enable screenr@screenr
```
Then check it's listed:
```bash
gnome-extensions list --enabled | grep screenr
```

**Recording fails or produces no file**  
Check the log:
```bash
cat $XDG_RUNTIME_DIR/screenr/daemon.log
```
Also try running `wf-recorder` manually once — GNOME may show a portal permission prompt that needs to be accepted.

**Hotkeys not responding**  
Go to GNOME Settings → Keyboard → Keyboard Shortcuts → Custom Shortcuts  
and confirm the three Screenr shortcuts are listed and not conflicting with others.

**No microphones appear in the selector**  
Make sure PipeWire or PulseAudio is running:
```bash
pactl info
```

**Audio missing from recording**  
Run mic selector (`Super+Alt+M`) and explicitly pick a device rather than using System Default.

---

## File locations reference

| Path | What it is |
|---|---|
| `~/.config/screenr/config` | Your settings |
| `~/.local/share/screenr/` | Installed scripts |
| `~/.local/share/gnome-shell/extensions/screenr@screenr/` | GNOME extension |
| `~/.local/bin/screenr-*` | CLI command symlinks |
| `~/Videos/` | Saved recordings |
| `~/Pictures/` | Saved screenshots |
| `$XDG_RUNTIME_DIR/screenr/` | Runtime state and logs |
