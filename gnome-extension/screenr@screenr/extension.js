import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import St from 'gi://St';
import Clutter from 'gi://Clutter';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

// Path to the flag file written by recorder-daemon.sh
const RUNTIME_DIR = GLib.get_user_runtime_dir();
const FLAG_FILE = `${RUNTIME_DIR}/screenr/recording-active`;
const POLL_INTERVAL_MS = 500; // check every 500ms

export default class WaylandRecorderExtension extends Extension {
    enable() {
        this._recording = false;
        this._indicator = null;
        this._dot = null;
        this._pulseTimer = null;
        this._pollTimer = null;

        this._buildIndicator();
        this._startPolling();
    }

    disable() {
        this._stopPolling();
        this._stopPulse();

        if (this._indicator) {
            this._indicator.destroy();
            this._indicator = null;
        }

        this._dot = null;
    }

    // ---- Build the top-bar button -------------------------------------------
    _buildIndicator() {
        // Use PanelMenu.Button with no menu (null)
        this._indicator = new PanelMenu.Button(0.0, 'Screenr', true);

        // Container to hold dot + optional label
        const box = new St.BoxLayout({
            style_class: 'panel-status-menu-box',
            vertical: false,
        });

        // The red recording dot
        this._dot = new St.Label({
            text: '⏺',
            style: `
                color: #ff3333;
                font-size: 14px;
                padding: 0 4px;
            `,
            y_align: Clutter.ActorAlign.CENTER,
        });

        box.add_child(this._dot);
        this._indicator.add_child(box);

        // Add to far right of top bar (before system indicators)
        Main.panel.addToStatusArea('screenr', this._indicator, 1, 'right');

        // Hidden by default
        this._indicator.hide();
    }

    // ---- Polling: check flag file every 500ms --------------------------------
    _startPolling() {
        this._pollTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, POLL_INTERVAL_MS, () => {
            const isRecording = GLib.file_test(FLAG_FILE, GLib.FileTest.EXISTS);

            if (isRecording && !this._recording) {
                this._recording = true;
                this._showDot();
            } else if (!isRecording && this._recording) {
                this._recording = false;
                this._hideDot();
            }

            return GLib.SOURCE_CONTINUE; // keep polling
        });
    }

    _stopPolling() {
        if (this._pollTimer !== null) {
            GLib.source_remove(this._pollTimer);
            this._pollTimer = null;
        }
    }

    // ---- Show red dot with pulsing animation --------------------------------
    _showDot() {
        this._indicator.show();
        this._startPulse();
    }

    _hideDot() {
        this._stopPulse();
        this._indicator.hide();

        // Restore full opacity in case pulse left it faded
        if (this._dot) {
            this._dot.set_opacity(255);
        }
    }

    // Simple opacity pulse: fade in/out every second
    _startPulse() {
        let fadeIn = true;
        this._pulseTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 600, () => {
            if (!this._dot) return GLib.SOURCE_REMOVE;
            this._dot.ease({
                opacity: fadeIn ? 255 : 80,
                duration: 550,
                mode: Clutter.AnimationMode.EASE_IN_OUT_SINE,
            });
            fadeIn = !fadeIn;
            return GLib.SOURCE_CONTINUE;
        });
    }

    _stopPulse() {
        if (this._pulseTimer !== null) {
            GLib.source_remove(this._pulseTimer);
            this._pulseTimer = null;
        }
    }
}
