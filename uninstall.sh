#!/bin/sh
# Removes what install.sh set up: the timer and the hotkeys. Keeps your settings and favorites
# (~/.config/linuxtweaks, ~/.local/state/linuxtweaks), this folder and of course your images.
systemctl --user disable --now linuxtweaks-wallpaper.timer 2>/dev/null
rm -f "$HOME/.config/systemd/user/linuxtweaks-wallpaper.service" "$HOME/.config/systemd/user/linuxtweaks-wallpaper.timer"
rm -f "$HOME/.config/systemd/user/linuxtweaks-wallpaper.timer.d/interval.conf"
rmdir "$HOME/.config/systemd/user/linuxtweaks-wallpaper.timer.d" 2>/dev/null
rm -f "$HOME"/.local/share/applications/linuxtweaks-wallpaper-*.desktop
kbuildsycoca6 >/dev/null 2>&1 || true
systemctl --user daemon-reload
echo "LinuxTweaks timer and hotkeys removed (settings and favorites kept)"
