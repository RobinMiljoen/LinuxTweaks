#!/bin/sh
# Sets up LinuxTweaks for the current user, running from this folder: the wallpaper timer and the hotkeys.
# Safe to run again (it rewrites the same files). Needs nothing extra installed. Undo with uninstall.sh.
set -e
DIR=$(cd "$(dirname "$0")" && pwd)
UNITS="$HOME/.config/systemd/user"
APPS="$HOME/.local/share/applications"
mkdir -p "$UNITS" "$APPS"

# Timer: one short run every 5 minutes, at the lowest CPU and disk priority (never competes with a game).
cat > "$UNITS/linuxtweaks-wallpaper.service" <<EOF
[Unit]
Description=LinuxTweaks: wallpaper change (if due)

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 $DIR/wallpaper.py tick
Nice=19
CPUSchedulingPolicy=idle
IOSchedulingClass=idle
EOF
cat > "$UNITS/linuxtweaks-wallpaper.timer" <<EOF
[Unit]
Description=LinuxTweaks: wallpaper every 5 minutes

[Timer]
OnStartupSec=5min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF

# Hotkeys: KDE picks up X-KDE-Shortcuts from these launchers (change them in System Settings > Shortcuts).
hotkey() {
    cat > "$APPS/linuxtweaks-wallpaper-$1.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=LinuxTweaks: $2
Exec=/usr/bin/python3 $DIR/wallpaper.py $1
Icon=preferences-desktop-wallpaper
NoDisplay=true
X-KDE-Shortcuts=$3
EOF
}
hotkey next  "Next wallpaper"            "Ctrl+Alt+Right"
hotkey prev  "Previous wallpaper"        "Ctrl+Alt+Left"
hotkey pause "Pause/resume wallpaper"    "Ctrl+Alt+P"
hotkey fav   "Favorite wallpaper on/off" "Ctrl+Alt+F"
hotkey block "Block wallpaper"           "Ctrl+Alt+B"
hotkey panel "Quick panel"               "Ctrl+Alt+Space"

kbuildsycoca6 >/dev/null 2>&1 || true   # tells KDE about the new launchers, so the hotkeys work right away
systemctl --user daemon-reload
systemctl --user enable --now linuxtweaks-wallpaper.timer
echo "LinuxTweaks installed from $DIR"
