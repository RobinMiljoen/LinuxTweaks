#!/bin/sh
# Key mirror: sets up the system service that lets a key (B) also press a virtual key (F13).
# Run it from your own account with sudo:   sudo ~/Projects/LinuxTweaks/keymirror-install.sh
# Safe to run again (after changing keymirror.py, run it again so the service gets the new copy).
# Undo everything with keymirror-uninstall.sh. Installs no packages.
set -e
[ "$(id -u)" = 0 ] || { echo "Run me with sudo: sudo $0"; exit 1; }
ME=${SUDO_USER:?Run me with sudo from your own account, not as root directly}
MYHOME=$(getent passwd "$ME" | cut -d: -f6)
DIR=$(cd "$(dirname "$0")" && pwd)
LIB=/usr/local/lib/linuxtweaks

echo "1/5 System user 'linuxtweaks-keymirror' (no login, no home), member of 'input' so it may read keyboards"
install -d -m 755 /etc/sysusers.d /etc/udev/rules.d
cat > /etc/sysusers.d/linuxtweaks-keymirror.conf <<EOF
u linuxtweaks-keymirror - "LinuxTweaks key mirror" - -
m linuxtweaks-keymirror input
EOF
systemd-sysusers /etc/sysusers.d/linuxtweaks-keymirror.conf

echo "2/5 udev rule: /dev/uinput (makes virtual keyboards) belongs to that user's group"
cat > /etc/udev/rules.d/70-linuxtweaks-keymirror.rules <<EOF
# LinuxTweaks key mirror: its service may create a virtual keyboard. Your own login keeps its access too.
# The device also carries an ACL (your login's access); with an ACL, the group's rights must be an ACL entry too.
KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="linuxtweaks-keymirror", MODE="0660", RUN+="/usr/bin/setfacl -m g:linuxtweaks-keymirror:rw /dev/uinput"
EOF
udevadm control --reload
udevadm trigger --action=change --sysname-match=uinput
udevadm settle

echo "3/5 Copy the code to $LIB (owned by root, so nothing in your home folder runs with these rights)"
install -d -m 755 "$LIB" "$LIB/config"
install -m 644 -o root -g root "$DIR/keymirror.py" "$LIB/keymirror.py"

echo "4/5 Your settings: $MYHOME/.config/linuxtweaks/keymirror (the service sees only this folder, read-only)"
sudo -u "$ME" python3 "$DIR/keymirror.py" init

echo "5/5 The service, locked down by systemd, started now and at every boot"
cat > /etc/systemd/system/linuxtweaks-keymirror.service <<EOF
[Unit]
Description=LinuxTweaks: key mirror (a key also presses a virtual F13-F24 key)
Documentation=file://$DIR/README.md

[Service]
ExecStart=/usr/bin/python3 -I -B $LIB/keymirror.py run
User=linuxtweaks-keymirror
Group=linuxtweaks-keymirror
SupplementaryGroups=input
Restart=on-failure
RestartSec=2
# Only your Key mirror settings folder, read-only; the rest of /home is hidden.
BindReadOnlyPaths=-$MYHOME/.config/linuxtweaks/keymirror:$LIB/config
RuntimeDirectory=linuxtweaks-keymirror
RuntimeDirectoryMode=0755
# Devices: read keyboards, write /dev/uinput, nothing else.
DevicePolicy=closed
DeviceAllow=char-input r
DeviceAllow=/dev/uinput w
# Everything else: no.
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateNetwork=yes
IPAddressDeny=any
RestrictAddressFamilies=AF_UNIX
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
ProtectProc=invisible
ProcSubset=pid
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
RemoveIPC=yes
UMask=0022
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable linuxtweaks-keymirror.service
systemctl restart linuxtweaks-keymirror.service
sleep 1
systemctl --no-pager --lines=5 status linuxtweaks-keymirror.service || true
echo
echo "Done. Settings: LinuxTweaks settings window, tab 'Key mirror'."
