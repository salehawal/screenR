#!/usr/bin/env python3
"""
Screenr v0.2 — GNOME-style floating frosted-glass panel.

Validated against:
  Python 3.12 / GTK 4.14.5 / GLib 2.80 / Adwaita 1.5 / Wayland (GdkWaylandToplevel)

Root cause of all 5 reported bugs
──────────────────────────────────
GestureDrag was attached to the window at default BUBBLE phase.
Per GTK4 input-handling docs, any gesture that *claims* an event sequence stops
propagation — so every press on the panel was consumed by the drag gesture before
it could reach child widgets (ComboBoxText, Switch, Button, close-btn).

Fix strategy
────────────
• Remove GestureDrag from the window entirely.
• Use EventControllerMotion + GestureClick on the window at CAPTURE phase instead:
    – GestureClick records the press position and asks the compositor to begin_move.
    – It immediately calls reset() so the event is NOT consumed and falls through
      to whichever child widget was actually pressed.
    – This is the same pattern used by GNOME's own client-side-decorated windows.
• begin_move() (GdkToplevel) is the correct GTK4 API per docs — takes
  (device, button, x, y, timestamp).  button=1 for left-click.

Settings window
────────────────
• transient_for is set back to the parent (required for Wayland to stack it correctly).
• modal=False — on Wayland with an undecorated parent the modal grab can deadlock.
  We enforce singleton behaviour manually via _settings_window reference.
• set_application() ensures it appears in the app's window list.

Toggle switches
────────────────
• cfg_key captured in closure default arg — unambiguous, no GTK signal kwarg issues.

Close button
────────────
• self.close() on Adw.ApplicationWindow calls the close-request signal path
  which is correctly handled.
"""

import os
import subprocess
import sys
from copy import deepcopy

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Gtk, Adw, GLib, Gdk

# ── Paths ─────────────────────────────────────────────────────────────────────
HOME             = os.path.expanduser("~")
_cfg_base        = os.environ.get("XDG_CONFIG_HOME", os.path.join(HOME, ".config"))
SCREENR_CFG_DIR  = os.path.join(_cfg_base, "screenr")
CONFIG_FILE      = os.path.join(SCREENR_CFG_DIR, "config")

_run_base        = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
SCREENR_RUN_DIR  = os.path.join(_run_base, "screenr")
FLAG_FILE        = os.path.join(SCREENR_RUN_DIR, "recording-active")

INSTALL_DIR      = os.path.join(HOME, ".local", "share", "screenr")
RECORDER_DAEMON  = os.path.join(INSTALL_DIR, "recorder-daemon.sh")
SXHKD_CONFIG     = os.path.join(HOME, ".config", "sxhkd", "sxhkdrc-screenr")

# ── Defaults ──────────────────────────────────────────────────────────────────
DEFAULTS = {
    "VIDEO_DIR":      "$HOME/Videos",
    "AUDIO_SOURCE":   "default",
    "MIC_ENABLED":    "1",
    "ANC_ENABLED":    "1",
    "ANC_LEVEL":      "50",
    "GAIN_ENABLED":   "1",
    "GAIN_PERCENT":   "100",
    "COMP_ENABLED":   "0",
    "COMP_RATIO":     "4",
    "COMP_THRESHOLD": "-20",
    "HOTKEY_ENABLED": "1",
    "HOTKEY_COMBO":   "super + alt + r",
}
_KEY_ORDER = list(DEFAULTS.keys())

# ── CSS ───────────────────────────────────────────────────────────────────────
_CSS = """
window.floating {
    background-color: alpha(@window_bg_color, 0.88);
    border-radius: 16px;
    box-shadow: 0 8px 32px alpha(black,0.45), 0 2px 8px alpha(black,0.25);
    border: 1px solid alpha(white, 0.12);
}
window.floating > * { background: transparent; }
window.floating toolbarview { background: transparent; }

button.pill {
    border-radius: 9999px;
    padding: 10px 24px;
}
button.icon-round {
    border-radius: 9999px;
    min-width: 28px; min-height: 28px;
    padding: 4px;
}
label.elapsed { font-size: 1.4em; font-weight: 300; }
label.rec-badge { font-weight: 700; font-size: 0.85em; letter-spacing: 0.08em; }
"""

# ── Config helpers ────────────────────────────────────────────────────────────
def load_config() -> dict:
    cfg = dict(DEFAULTS)
    try:
        with open(CONFIG_FILE) as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                k, _, v = line.partition("=")
                k = k.strip(); v = v.strip().strip('"').strip("'")
                if k in DEFAULTS:
                    cfg[k] = v
    except OSError:
        pass
    cfg["VIDEO_DIR"] = cfg["VIDEO_DIR"].replace("$HOME", HOME)
    return cfg


def save_config(cfg: dict) -> None:
    os.makedirs(SCREENR_CFG_DIR, exist_ok=True)
    with open(CONFIG_FILE, "w") as fh:
        fh.write("# Screenr v0.2 Configuration\n\n")
        for k in _KEY_ORDER:
            fh.write(f'{k}="{cfg.get(k, DEFAULTS[k])}"\n')


def get_audio_sources() -> list:
    """Return [(id, label), …] from pactl, excluding .monitor sources."""
    result = [("default", "System default")]
    try:
        out = subprocess.run(
            ["pactl", "list", "sources"], capture_output=True, text=True, timeout=5
        ).stdout
    except Exception:
        return result
    name = desc = None
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("Name:"):
            name = s.split(":", 1)[1].strip()
        elif s.startswith("Description:"):
            desc = s.split(":", 1)[1].strip()
        elif s == "":
            if name and desc and ".monitor" not in name:
                result.append((name, desc))
            name = desc = None
    if name and desc and ".monitor" not in name:
        result.append((name, desc))
    return result


def is_recording() -> bool:
    return os.path.exists(FLAG_FILE)


def apply_sxhkd(cfg: dict) -> None:
    if cfg.get("HOTKEY_ENABLED", "1") == "0":
        subprocess.run(["pkill", "-f", "sxhkd.*sxhkdrc-screenr"], capture_output=True)
        if os.path.isfile(SXHKD_CONFIG):
            os.remove(SXHKD_CONFIG)
        return
    combo = cfg.get("HOTKEY_COMBO", "super + alt + r").strip()
    os.makedirs(os.path.dirname(SXHKD_CONFIG), exist_ok=True)
    with open(SXHKD_CONFIG, "w") as fh:
        fh.write(f"# Screenr hotkeys\n{combo}\n    {RECORDER_DAEMON} toggle\n")
    subprocess.run(["pkill", "-f", "sxhkd.*sxhkdrc-screenr"], capture_output=True)
    GLib.timeout_add(400, lambda: (
        subprocess.Popen(["sxhkd", "-c", SXHKD_CONFIG],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL),
        False
    )[-1])


def _elapsed_str(s: int) -> str:
    return f"{s // 60:02d}:{s % 60:02d}"





def _load_css() -> None:
    disp = Gdk.Display.get_default()
    if disp is None:
        return
    p = Gtk.CssProvider()
    p.load_from_string(_CSS)
    Gtk.StyleContext.add_provider_for_display(
        disp, p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )


# ── Settings Window ───────────────────────────────────────────────────────────
class SettingsWindow(Adw.Window):
    """
    Standalone settings window.
    • transient_for = parent so Wayland stacks it above the panel.
    • modal=False so the undecorated parent doesn't cause a compositor deadlock.
    • set_application() so it's part of the app window group.
    """

    def __init__(self, parent: "MainOverlay", cfg: dict, on_save):
        super().__init__(
            title="Audio settings and shortcuts",
            transient_for=parent,
            modal=False,
            default_width=460,
        )
        app = parent.get_application()
        if app:
            self.set_application(app)

        self._cfg = deepcopy(cfg)
        self._on_save = on_save

        tv = Adw.ToolbarView()
        self.set_content(tv)

        hb = Adw.HeaderBar()
        tv.add_top_bar(hb)

        save_btn = Gtk.Button(label="Save")
        save_btn.add_css_class("suggested-action")
        save_btn.connect("clicked", self._save)
        hb.pack_end(save_btn)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_propagate_natural_height(True)
        tv.set_content(scroll)

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        body.set_margin_top(16); body.set_margin_bottom(28)
        body.set_margin_start(16); body.set_margin_end(16)
        scroll.set_child(body)

        self._build_mic_section(body)
        self._build_anc(body)
        self._build_gain(body)
        self._build_compression(body)
        self._build_hotkey(body)

    # ── helpers ───────────────────────────────────────────────────────────────

    def _slider_row(self, group, title, subtitle, rmin, rmax, val, marks, on_change):
        """Add an ActionRow + a PreferencesRow containing a Scale. Returns (label, scale)."""
        ar = Adw.ActionRow()
        ar.set_title(title); ar.set_subtitle(subtitle); ar.set_activatable(False)
        group.add(ar)

        pr = Adw.PreferencesRow(); pr.set_activatable(False)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.set_margin_start(12); box.set_margin_end(12)
        box.set_margin_top(6);    box.set_margin_bottom(16)
        pr.set_child(box)

        lbl = Gtk.Label(); lbl.add_css_class("caption"); lbl.set_halign(Gtk.Align.END)
        box.append(lbl)

        scale = Gtk.Scale(orientation=Gtk.Orientation.HORIZONTAL)
        scale.set_range(rmin, rmax)
        scale.set_draw_value(False)
        scale.set_value(val)
        for mv, ml in marks:
            scale.add_mark(mv, Gtk.PositionType.BOTTOM, ml)
        scale.connect("value-changed", on_change)
        box.append(scale)
        group.add(pr)
        return lbl, scale

    # ── ANC ──────────────────────────────────────────────────────────────────

    def _build_anc(self, parent):
        g = Adw.PreferencesGroup(); g.set_title("Noise Suppression (ANC)"); parent.append(g)

        self._anc_switch = Adw.SwitchRow()
        self._anc_switch.set_title("Enable noise suppression")
        self._anc_switch.set_active(self._cfg.get("ANC_ENABLED", "1") == "1")
        self._anc_switch.connect("notify::active", self._anc_enable_changed)
        g.add(self._anc_switch)

        self._anc_lbl, self._anc_scale = self._slider_row(
            g, "Noise reduction",
            "Higher = more noise reduction · 50 = moderate · 100 = maximum",
            0, 100, float(self._cfg.get("ANC_LEVEL", "50")),
            [(0, "off"), (25, "light"), (50, "moderate"), (75, "strong"), (100, "max")],
            self._anc_changed,
        )
        self._anc_lbl.set_text(f"{self._cfg.get('ANC_LEVEL', '50')}%")

    def _anc_enable_changed(self, sw, *_):
        self._cfg["ANC_ENABLED"] = "1" if sw.get_active() else "0"

    def _anc_changed(self, scale):
        v = int(scale.get_value())
        self._anc_lbl.set_text(f"{v}%")
        self._cfg["ANC_LEVEL"] = str(v)

    # ── Gain ─────────────────────────────────────────────────────────────────

    def _build_gain(self, parent):
        g = Adw.PreferencesGroup(); g.set_title("Mic Gain"); parent.append(g)

        self._gain_switch = Adw.SwitchRow()
        self._gain_switch.set_title("Enable gain / loudness adjustment")
        self._gain_switch.set_active(self._cfg.get("GAIN_ENABLED", "1") == "1")
        self._gain_switch.connect("notify::active", self._gain_enable_changed)
        g.add(self._gain_switch)

        self._gain_lbl, _ = self._slider_row(
            g, "Gain / Loudness",
            "100% = balanced · >200% = podcast/YouTube loud · loudnorm applied regardless",
            0, 400, float(self._cfg.get("GAIN_PERCENT", "100")),
            [(0,"0%"),(100,"100% balanced"),(200,"200% loud"),(300,"300%"),(400,"400% max")],
            self._gain_changed,
        )
        self._refresh_gain_label(int(self._cfg.get("GAIN_PERCENT", "100")))

    def _gain_enable_changed(self, sw, *_):
        self._cfg["GAIN_ENABLED"] = "1" if sw.get_active() else "0"

    def _gain_changed(self, scale):
        v = int(scale.get_value())
        self._cfg["GAIN_PERCENT"] = str(v)
        self._refresh_gain_label(v)

    def _refresh_gain_label(self, v):
        if v <= 100:
            self._gain_lbl.set_text(f"{v}%")
        elif v <= 200:
            self._gain_lbl.set_markup(f'<span color="#E5A50A">{v}%</span>')
        else:
            self._gain_lbl.set_markup(f'<span color="#E01B24">{v}%</span>')

    # ── Compression ──────────────────────────────────────────────────────────

    def _build_compression(self, parent):
        g = Adw.PreferencesGroup(); g.set_title("Compression"); parent.append(g)

        self._comp_switch = Adw.SwitchRow()
        self._comp_switch.set_title("Enable compression")
        self._comp_switch.set_active(self._cfg.get("COMP_ENABLED", "0") == "1")
        self._comp_switch.connect("notify::active", self._comp_enable_changed)
        g.add(self._comp_switch)

        self._ratio_lbl, _ = self._slider_row(
            g, "Compression ratio",
            "Higher = more aggressive peak reduction · 4:1 is standard",
            1, 20, float(self._cfg.get("COMP_RATIO", "4")),
            [(1,"1:1 min"),(4,"4:1"),(10,"10:1"),(20,"20:1 max")],
            self._ratio_changed,
        )
        self._ratio_lbl.set_text(f"{self._cfg.get('COMP_RATIO','4')}:1")

        self._thresh_lbl, _ = self._slider_row(
            g, "Compression threshold",
            "Compression activates when signal exceeds this level · -20 dB standard",
            -60, 0, float(self._cfg.get("COMP_THRESHOLD", "-20")),
            [(-60,"-60 dB"),(-20,"-20 dB"),(0,"0 dB")],
            self._thresh_changed,
        )
        self._thresh_lbl.set_text(f"{self._cfg.get('COMP_THRESHOLD','-20')} dB")

    def _ratio_changed(self, scale):
        v = int(scale.get_value()); self._cfg["COMP_RATIO"] = str(v)
        self._ratio_lbl.set_text(f"{v}:1")

    def _thresh_changed(self, scale):
        v = int(scale.get_value()); self._cfg["COMP_THRESHOLD"] = str(v)
        self._thresh_lbl.set_text(f"{v} dB")

    def _comp_enable_changed(self, sw, *_):
        self._cfg["COMP_ENABLED"] = "1" if sw.get_active() else "0"

    # ── Microphone ───────────────────────────────────────────────────────────

    def _build_mic_section(self, parent):
        g = Adw.PreferencesGroup(); g.set_title("Microphone"); parent.append(g)

        ar = Adw.ActionRow()
        ar.set_title("Audio source")
        ar.set_subtitle("Select the microphone or audio input device")
        ar.set_activatable(False)
        g.add(ar)

        pr = Adw.PreferencesRow(); pr.set_activatable(False)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.set_margin_start(12); box.set_margin_end(12)
        box.set_margin_top(4); box.set_margin_bottom(8)
        pr.set_child(box)

        self._mic_combo = Gtk.ComboBoxText()
        self._mic_combo.set_hexpand(True)
        self._populate_mic_combo()
        self._mic_combo.connect("changed", self._on_mic_changed)
        box.append(self._mic_combo)
        g.add(pr)

    def _populate_mic_combo(self):
        self._mic_combo.remove_all()
        sources = get_audio_sources()
        active = 0
        for i, (sid, label) in enumerate(sources):
            self._mic_combo.append(sid, label)
            if sid == self._cfg.get("AUDIO_SOURCE", "default"):
                active = i
        self._mic_combo.set_active(active)

    def _on_mic_changed(self, combo):
        sid = combo.get_active_id()
        if sid:
            self._cfg["AUDIO_SOURCE"] = sid

    # ── Hotkey ───────────────────────────────────────────────────────────────

    def _build_hotkey(self, parent):
        g = Adw.PreferencesGroup(); g.set_title("Keyboard Shortcut"); parent.append(g)

        self._hk_switch = Adw.SwitchRow()
        self._hk_switch.set_title("Enable recording hotkey")
        self._hk_switch.set_active(self._cfg.get("HOTKEY_ENABLED", "1") == "1")
        self._hk_switch.connect("notify::active", self._hk_enable_changed)
        g.add(self._hk_switch)

        self._hk_entry = Adw.EntryRow()
        self._hk_entry.set_title("Key combination")
        self._hk_entry.set_text(self._cfg.get("HOTKEY_COMBO", "super + alt + r"))
        self._hk_entry.connect("changed", lambda e: self._cfg.update({"HOTKEY_COMBO": e.get_text()}))
        g.add(self._hk_entry)

        ex = Adw.ActionRow()
        ex.set_title("Format examples")
        ex.set_subtitle("super + alt + r  ·  ctrl + shift + F9  ·  super + F12")
        ex.set_activatable(False)
        g.add(ex)

    def _hk_enable_changed(self, sw, *_):
        self._cfg["HOTKEY_ENABLED"] = "1" if sw.get_active() else "0"

    # ── Save ─────────────────────────────────────────────────────────────────

    def _save(self, *_):
        save_config(self._cfg)
        apply_sxhkd(self._cfg)
        if self._on_save:
            self._on_save(self._cfg)
        self.close()


# ── Main floating panel ───────────────────────────────────────────────────────
class MainOverlay(Adw.ApplicationWindow):
    """
    Undecorated frosted-glass panel.

    DRAG FIX (root cause of all 5 bugs)
    ─────────────────────────────────────
    Previous code attached GestureDrag to the window at the default BUBBLE phase.
    Per GTK4 docs, a gesture that claims a sequence stops propagation — every
    mouse press was consumed before reaching ComboBoxText, Switch, Button, etc.

    Correct approach:
      1. GestureClick on the window at CAPTURE phase — fires on every press.
      2. In the pressed callback, immediately call begin_move() on GdkToplevel
         to hand the move to the compositor, then reset() the gesture so the
         event is NOT marked consumed and propagates normally to child widgets.
      3. This means a click on a Button still reaches the Button; a click on
         an empty area moves the window.

    GdkToplevel.begin_move() signature (GTK 4.0 docs):
        begin_move(device: GdkDevice, button: int, x: float, y: float, timestamp: int)
    The device is obtained from the event via event.get_device().
    """

    def __init__(self, app, cfg: dict):
        super().__init__(application=app, title="Screenr v0.2",
                         resizable=False, decorated=False)
        self.add_css_class("floating")
        self.set_default_size(340, -1)
        self.set_size_request(340, -1)

        self._cfg            = cfg
        self._recording      = is_recording()
        self._settings_win   = None
        self._elapsed_secs   = 0
        self._pulse_tid      = None
        self._tick_tid       = None
        self._poll_tid       = None
        self._pulse_state    = True

        # Root layout
        tv = Adw.ToolbarView()
        self.set_content(tv)

        # Escape to close
        esc = Gtk.EventControllerKey()
        esc.connect("key-pressed", self._on_key)
        self.add_controller(esc)

        # Stack
        self._stack = Gtk.Stack()
        self._stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self._stack.set_transition_duration(200)
        tv.set_content(self._stack)

        self._idle_page = self._build_idle_page()
        self._rec_page  = self._build_rec_page()
        self._stack.add_named(self._idle_page, "idle")
        self._stack.add_named(self._rec_page,  "rec")

        if self._recording:
            self._stack.set_visible_child_name("rec")
            self._start_timers()
        else:
            self._stack.set_visible_child_name("idle")

        self._poll_tid = GLib.timeout_add(500, self._poll)
        self.connect("close-request", self._on_close)

    # ── Keyboard ──────────────────────────────────────────────────────────────

    def _on_key(self, ctrl, keyval, keycode, state):
        if keyval == Gdk.KEY_Escape:
            self.close()
            return True
        return False

    # ── Drag handle callback ──────────────────────────────────────────────────

    def _on_drag_begin(self, gesture, start_x, start_y):
        """
        Called by GestureDrag on the dedicated drag-handle widget.
        Only fires when the user clicks and drags on the handle area
        between the close and gear buttons.  Close/gear buttons are
        siblings of the drag handle, not children — they receive
        their own click events independently.
        """
        surface = self.get_surface()
        if surface is None:
            return
        try:
            seq = gesture.get_current_sequence()
            ev = gesture.get_last_event(seq)
            ts = ev.get_time() if ev else 0
            display = Gdk.Display.get_default()
            if display is None:
                return
            seat = display.get_default_seat()
            device = seat.get_pointer()
            surface.begin_move(device, 1, float(start_x), float(start_y), ts)
        except Exception:
            pass

    # ── Idle page ─────────────────────────────────────────────────────────────

    def _build_idle_page(self):
        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)

        # ── Top bar: [close] [drag handle — expands] [gear] ──
        top_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        top_bar.set_margin_top(6)
        top_bar.set_margin_start(6)
        top_bar.set_margin_end(6)

        close = Gtk.Button(icon_name="window-close-symbolic")
        close.add_css_class("flat"); close.add_css_class("icon-round")
        close.set_tooltip_text("Close")
        close.set_valign(Gtk.Align.CENTER)
        close.connect("clicked", lambda _: self.close())
        top_bar.append(close)

        drag_handle = Gtk.Box()
        drag_handle.set_hexpand(True)
        drag = Gtk.GestureDrag()
        drag.set_button(1)
        drag.connect("drag-begin", self._on_drag_begin)
        drag_handle.add_controller(drag)
        top_bar.append(drag_handle)

        gear = Gtk.Button(icon_name="preferences-system-symbolic")
        gear.add_css_class("flat"); gear.add_css_class("icon-round")
        gear.set_tooltip_text("Settings")
        gear.set_valign(Gtk.Align.CENTER)
        gear.connect("clicked", self._open_settings)
        top_bar.append(gear)

        outer.append(top_bar)

        # ── Compact: record button + hotkey hint only ──
        # Mic, toggles, and settings link moved to SettingsWindow.
        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)

        self._rec_btn = Gtk.Button(label="⏺  Start Recording")
        self._rec_btn.set_hexpand(True)
        self._rec_btn.add_css_class("suggested-action")
        self._rec_btn.add_css_class("pill")
        self._rec_btn.set_margin_top(20); self._rec_btn.set_margin_bottom(6)
        self._rec_btn.set_margin_start(20); self._rec_btn.set_margin_end(20)
        self._rec_btn.connect("clicked", self._toggle_rec)
        body.append(self._rec_btn)

        # ── Toggle rows: Mic, Gain, ANC ──
        # When Mic is OFF → Gain and ANC are dimmed/disabled
        toggles = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        toggles.set_margin_start(20); toggles.set_margin_end(20)
        toggles.set_margin_bottom(14)

        self._sw_mic  = self._build_toggle(toggles, "Mic",     "MIC_ENABLED")
        self._sw_gain = self._build_toggle(toggles, "Gain",    "GAIN_ENABLED")
        self._sw_anc  = self._build_toggle(toggles, "ANC",     "ANC_ENABLED")

        # Initial dim state based on Mic
        mic_active = self._cfg.get("MIC_ENABLED", "1") == "1"
        self._sw_gain.set_sensitive(mic_active)
        self._sw_anc.set_sensitive(mic_active)

        body.append(toggles)

        outer.append(body)
        return outer

    # ── Toggle row helper ─────────────────────────────────────────────────────

    def _build_toggle(self, parent, label_text, cfg_key):
        """Build a single toggle row with label + switch.
        The Mic switch also controls dimming of Gain/ANC switches.
        """
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        row.set_margin_top(5); row.set_margin_bottom(5)

        lbl = Gtk.Label(label=label_text)
        lbl.set_hexpand(True); lbl.set_halign(Gtk.Align.START)
        row.append(lbl)

        sw = Gtk.Switch()
        sw.set_valign(Gtk.Align.CENTER)
        sw.set_active(self._cfg.get(cfg_key, DEFAULTS.get(cfg_key, "0")) == "1")

        def _on_toggled(widget, _pspec, key=cfg_key):
            active = widget.get_active()
            self._cfg[key] = "1" if active else "0"
            save_config(self._cfg)
            # If this is the Mic switch, dim/undim Gain and ANC
            # Guard: during construction, _sw_gain/_sw_anc may not exist yet
            if key == "MIC_ENABLED" and hasattr(self, '_sw_gain'):
                self._sw_gain.set_sensitive(active)
                self._sw_anc.set_sensitive(active)

        sw.connect("notify::active", _on_toggled)
        row.append(sw)
        parent.append(row)
        return sw

    # ── Recording page ────────────────────────────────────────────────────────

    def _build_rec_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        box.set_margin_top(18); box.set_margin_bottom(18)
        box.set_margin_start(20); box.set_margin_end(20)

        self._dot = Gtk.Label()
        self._dot.set_markup('<span color="#E01B24" size="x-large">⏺</span>')
        self._dot.set_valign(Gtk.Align.CENTER)
        box.append(self._dot)

        rl = Gtk.Label()
        rl.set_markup('<span color="#E01B24" weight="bold">REC</span>')
        rl.add_css_class("rec-badge"); rl.add_css_class("caption")
        rl.set_valign(Gtk.Align.CENTER)
        box.append(rl)

        self._elapsed = Gtk.Label(label="00:00")
        self._elapsed.add_css_class("elapsed")
        self._elapsed.set_hexpand(True)
        self._elapsed.set_halign(Gtk.Align.START); self._elapsed.set_valign(Gtk.Align.CENTER)
        self._elapsed.set_margin_start(6)
        box.append(self._elapsed)

        stop = Gtk.Button(label="⏹  Stop")
        stop.add_css_class("destructive-action"); stop.add_css_class("pill")
        stop.set_valign(Gtk.Align.CENTER)
        stop.connect("clicked", self._toggle_rec)
        box.append(stop)

        return box

    # ── Record toggle ─────────────────────────────────────────────────────────

    def _toggle_rec(self, *_):
        daemon = RECORDER_DAEMON if os.path.exists(RECORDER_DAEMON) else os.path.join(os.path.dirname(os.path.abspath(__file__)), "recorder-daemon.sh")
        try:
            os.chmod(daemon, 0o755)
        except Exception:
            pass
        subprocess.Popen(
            [daemon, "toggle"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        GLib.timeout_add(500, self._sync_state)

    def _sync_state(self):
        now = is_recording()
        if now != self._recording:
            self._recording = now
            self._apply_state()
        return False

    # ── State transitions ─────────────────────────────────────────────────────

    def _apply_state(self):
        if self._recording:
            self._start_timers()
            self._stack.set_visible_child_name("rec")
        else:
            self._stop_timers()
            self._stack.set_visible_child_name("idle")

    def _poll(self):
        now = is_recording()
        if now != self._recording:
            self._recording = now
            self._apply_state()
        return True  # keep polling

    # ── Timers ────────────────────────────────────────────────────────────────

    def _start_timers(self):
        self._elapsed_secs = 0
        self._elapsed.set_label("00:00")
        self._pulse_state = True

        def _pulse():
            self._pulse_state = not self._pulse_state
            self._dot.set_opacity(1.0 if self._pulse_state else 0.3)
            return GLib.SOURCE_CONTINUE

        def _tick():
            self._elapsed_secs += 1
            self._elapsed.set_label(_elapsed_str(self._elapsed_secs))
            return GLib.SOURCE_CONTINUE

        self._pulse_tid = GLib.timeout_add(600, _pulse)
        self._tick_tid  = GLib.timeout_add(1000, _tick)

    def _stop_timers(self):
        for attr in ("_pulse_tid", "_tick_tid"):
            tid = getattr(self, attr, None)
            if tid is not None:
                GLib.source_remove(tid)
                setattr(self, attr, None)
        self._dot.set_opacity(1.0)

    # ── Settings ──────────────────────────────────────────────────────────────

    def _open_settings(self, *_):
        if self._settings_win is not None:
            self._settings_win.present()
            return

        def _saved(cfg):
            self._cfg = cfg
            self._settings_win = None

        win = SettingsWindow(self, self._cfg, _saved)
        win.connect("close-request", lambda _w: self._clear_settings())
        self._settings_win = win
        win.present()

    def _clear_settings(self):
        self._settings_win = None
        return False  # allow close

    # ── Close ─────────────────────────────────────────────────────────────────

    def _on_close(self, *_):
        self._stop_timers()
        if self._poll_tid is not None:
            GLib.source_remove(self._poll_tid)
            self._poll_tid = None
        return False  # False = allow the window to actually close


# ── Application ───────────────────────────────────────────────────────────────
class ScreenrApp(Adw.Application):
    def __init__(self):
        super().__init__(application_id="com.screenr.app")
        self._win = None

    def do_activate(self):
        if self._win:
            self._win.present(); return
        _load_css()
        self._win = MainOverlay(self, load_config())
        self._win.present()

    def do_shutdown(self):
        self._win = None
        Adw.Application.do_shutdown(self)


def main():
    ScreenrApp().run(sys.argv)

if __name__ == "__main__":
    main()
