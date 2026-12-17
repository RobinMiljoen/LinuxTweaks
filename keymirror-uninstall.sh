#!/bin/sh
# Removes what keymirror-install.sh set up. Run: sudo ~/Projects/LinuxTweaks/keymirror-uninstall.sh
# Keeps your settings (~/.config/linuxtweaks/keymirror). Your KDE keyboard option "F13-F24 as usual
# function keys" and the apps' shortcuts stay as they are (change them in System Settings if you like).
[ "$(id -u)" = 0 ] || { echo "Run me with sudo: sudo $0"; exit 1; }
LIB=/usr/local/lib/linuxtweaks

echo "Stop and remove the service"
systemctl disable --now linuxtweaks-keymirror.service 2>/dev/null
rm -f /etc/systemd/system/linuxtweaks-keymirror.service
systemctl daemon-reload

echo "Remove the udev rule (/dev/uinput goes back to how it was)"
rm -f /etc/udev/rules.d/70-linuxtweaks-keymirror.rules
setfacl -x g:linuxtweaks-keymirror /dev/uinput 2>/dev/null
udevadm control --reload
udevadm trigger --action=change --sysname-match=uinput

echo "Remove the installed code"
rm -f "$LIB/keymirror.py"
rmdir "$LIB/config" "$LIB" 2>/dev/null

echo "Remove the system user"
rm -f /etc/sysusers.d/linuxtweaks-keymirror.conf
userdel linuxtweaks-keymirror 2>/dev/null
groupdel linuxtweaks-keymirror 2>/dev/null
echo "Key mirror removed (your settings are kept)"
