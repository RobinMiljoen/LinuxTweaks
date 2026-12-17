# LinuxTweaks - guide for AI agents

Read this first. README.md has the user-facing details (keys, windows, where files are). This file says what
the project is for, how it works, why it's built this way, and how to work on it safely.

## Purpose

**LinuxTweaks** is the Linux counterpart of Robin's Windows tray app *WindowsTweaks*: small tweaks that fix
annoyances or add features in a lightweight way. Repo: <https://github.com/RobinMiljoen/LinuxTweaks> (branch `main`),
checked out at `~/Projects/LinuxTweaks`, and it runs straight from there. Current tweaks: **Wallpaper** (a port of
WindowsTweaks' Wallpaper tweak) and **Key mirror** (new on Linux: a key also presses a virtual F13-F24 key, so
apps like Discord can have global keybinds without KDE swallowing the key). New tweaks get their own script next to `wallpaper.py` and their own section in
README.md and here; shared names use the `linuxtweaks` prefix (`linuxtweaks-<tweak>` for units and launchers). Owner: Robin, who is
learning Linux: explain each step briefly in plain words. Machine: CachyOS, KDE Plasma 6, **Wayland**, AMD RX 7700 XT,
gaming PC, two screens (2560x1440 left, 1920x1080 right).

The Windows source is on the mounted Windows drive: `/run/media/robin/A0629E99629E73AE/WindowsTweaks`
(`src/Rotator.cs`, `src/GameCheck.cs`, `src/Config.cs`, `README.md`, `AGENTS.md`, `app/state.json`).
**That drive is read-only for us: never write to it.**

## What Robin wants (rules)

1. **Lowest possible footprint, must not hurt gaming.** No always-running daemon. 0% CPU idle. Work happens in
   short runs (timer, hotkey) or while a window is open. The timer service runs at Nice=19, idle CPU and IO class.
   **One approved exception (2026-12-17): the Key mirror service** (it has to see key presses as they happen).
   It must stay ~0% CPU: blocking `select()`, no polling, no extra input lag. Normal priority (not Nice=19: a
   delayed key would be lag).
2. **Never modify, move or delete image files.** They are only read. Block = a name in `state.json`, nothing else.
3. **Ask before installing anything** with pacman or yay, and say exactly what and why. So far nothing was
   installed; everything uses python3 (stdlib only), qdbus6, busctl/systemd, notify-send, spectacle and Qt's `qml`
   runner with Kirigami, all already on the system.
4. **Small, readable code.** Keep `wallpaper.py` one file with plain functions; port behaviour from `Rotator.cs` rather
   than inventing new behaviour.
5. **Feel like the original** (Robin asked for this after a plain kdialog list was "not very intuitive"):
   the quick panel and the settings window copy the Windows layout and wording.

## Files

| File | What |
|---|---|
| `wallpaper.py` | The Wallpaper tweak: settings, shuffle bag, game check, applying wallpapers, the bridge for the windows. |
| `panel.qml` | Quick panel (Ctrl+Alt+Space). Frameless, closes on Esc or focus loss. |
| `settings.qml` | Settings window: "Wallpaper" page (Kirigami FormLayout), "Images" page (thumbnail grid), "Key mirror" page. |
| `keymirror.py` | The Key mirror tweak. `run` = the system service (root-owned copy in `/usr/local/lib/linuxtweaks/`); `init` = write default settings; `ui_*` = the Key mirror page's side of the bridge (imported by `wallpaper.py` only for the settings window). |
| `keymirror-install.sh` / `keymirror-uninstall.sh` | Run by Robin with `sudo`. Install: system user, udev rule, root-owned code copy, default settings, hardened unit, enable+start. Run again after changing `keymirror.py` (the page says "an older copy" until then). Uninstall keeps the settings. |
| `~/.config/linuxtweaks/keymirror/keymirror.json` | `enabled`, `maps` (`[{from, to}]`, Linux evdev key codes; `to` is 183-194 = F13-F24), `mod_variants`. Dir 0755, file 0644 (the service reads it as its own user). |
| `/etc/systemd/system/linuxtweaks-keymirror.service`, `/etc/udev/rules.d/70-linuxtweaks-keymirror.rules`, `/etc/sysusers.d/linuxtweaks-keymirror.conf`, `/usr/local/lib/linuxtweaks/{keymirror.py,config/}` | Written by `keymirror-install.sh` (root). |
| `~/.config/kxkbrc` | Created 2026-12-17 by the Key mirror page (it didn't exist before): `Options=fkeys:basic_13-24` plus the same layout KDE used (`us`, model `pc105`). Deleting the file returns to the old state. |
| `active.js` | One-off KWin script: prints `LT {pid, cls, full, x, y}` for the active window and mouse. |
| `README.md` | For Robin. |
| `install.sh` / `uninstall.sh` | Write (or remove) the timer units and hotkey launchers below, pointing at this folder. Run again after moving the folder or changing hotkey defaults. Uninstall keeps settings and state. |
| `~/.config/linuxtweaks/settings.json` | Settings; missing keys fall back to `DEFAULTS` in `wallpaper.py`. |
| `~/.local/state/linuxtweaks/state.json` | `bag`, `seen`, `history` (list of frames, one path per Plasma screen), `index`, `favorites`, `blocked` (file names), `paused`, `changed` (epoch of last change). |
| `~/.config/systemd/user/linuxtweaks-wallpaper.{timer,service}` | Timer every 5 min (`OnStartupSec`/`OnUnitActiveSec`), oneshot `wallpaper.py tick`. An interval other than 5 is written as a drop-in `linuxtweaks-wallpaper.timer.d/interval.conf` by `save_settings`. Written by `install.sh`. |
| `~/.local/share/applications/linuxtweaks-wallpaper-{next,prev,pause,fav,block,panel}.desktop` | Hotkeys via `X-KDE-Shortcuts=`; kglobalaccel component `/component/linuxtweaks_wallpaper_<cmd>_desktop`. Written by `install.sh`. |

Commands: `wallpaper.py tick | next | prev | pause | fav [screen] | block [screen] | panel | settings [images|keys]`,
`keymirror.py run | init`.

## How it works

- **Rotation** (`scan`, `refill`, `pop`, `resolve`, `next_frame`): a direct port of `Rotator.cs`. Shuffle bag;
  favorites get `fav_weight - 1` extra copies inserted in later segments of the bag so they don't come back to
  back. History of 200 frames; Previous moves `index` back, Next replays forward before picking new images.
  Blocked or deleted files in a frame are replaced on the fly. First run (empty bag and seen) does a full
  `refill` so favorites are weighted from the start.
- **Applying:** Plasma desktop scripting over D-Bus (`org.kde.PlasmaShell.evaluateScript`), per desktop by
  `d.screen`, plugin `org.kde.image`, keys `Image` (file:// URL), `FillMode` (2 = Scaled and cropped) and `Color` (`#000000`). Same
  mechanism as `plasma-apply-wallpaperimage`, but per screen.
- **Game check** (`busy`, `is_game`; only on `tick`): Wayland gives no "foreground window" API to normal apps,
  so `kwin_info()` loads `active.js` through `org.kde.kwin.Scripting`, runs it, unloads it, and reads its
  `print()` back from the journal (`journalctl --user -u plasma-kwin_wayland --since=@<ts>`, retried up to 1 s).
  Then `/proc/<pid>/exe`, `cmdline` and `environ` are checked for `GAME_DIRS` or `SteamGameId` (not 0). The Steam
  client itself doesn't count. gamemode is asked over D-Bus (`ClientCount`; gamemode isn't installed now, the
  call just fails quietly). Separate switches: `pause_games`, `pause_fullscreen`.
- **Screen under the mouse** (fav/block hotkeys): mouse position from `active.js`, screen rectangles from
  Plasma's `screenGeometry()`; both are logical coordinates.
- **Locking:** `main()` holds `flock` on `state.lock`, so the timer and a hotkey never write at once. The
  windows run outside the lock; each command they send takes the lock for its own short run.
- **Windows (panel/settings) protocol:** `wallpaper.py` writes a view JSON to `$XDG_RUNTIME_DIR/linuxtweaks-<which>.json`, then
  starts `/usr/lib/qt6/bin/qml <file>.qml -- <viewfile> [page]` with `QML_XHR_ALLOW_FILE_READ=1`,
  `QT_QUICK_CONTROLS_STYLE=org.kde.desktop`, `QT_MESSAGE_PATTERN=%{message}` and `QT_FORCE_STDERR_LOGGING=1`
  (see Decisions). QML reads the view with a
  synchronous `XMLHttpRequest` on `file://` and sends commands as `console.log("LT " + JSON)` (stderr). Python
  runs each command and rewrites the view (new `rev`). The panel polls every 300 ms while open; the settings
  window reads once and again after Save (it waits for `rev` to change). **Only Python writes files.**
  Settings window Save sends one `{"cmd":"save", "settings":…, "marks":{favorites, blocked}}`. Marks for names
  not found in any folder are kept.
- **Opening settings from the panel** (`open_settings`): "Settings…" / "Manage images…" send
  `{"cmd":"window","page":…}`; Python starts `wallpaper.py settings [images]` with `systemd-run --user` as its own
  unit `app-linuxtweaks-wallpaper-settings.service` (`--slice=app.slice --collect -p Type=exec`), then the panel
  quits. The fixed unit name keeps it to one settings window (two would share one view file); if it's taken,
  a notification says the window is already open.
- **Images page loads thumbnails lazily:** a tile sets its `Image.source` only once it has been placed by
  `Flow`/`Column` and is within one screen of the view (then it stays loaded). Before that, `Repeater` made all
  tiles at once and Qt decoded every original (mostly 4K, some 8K; PNGs decode at full size) one after another.
- **Timer vs manual changes:** `tick` skips when the last change was less than `interval - 30 s` ago, so a
  manual Next resets the wait, like `NextChangeUtc` on Windows.

- **Key mirror service** (`keymirror.py run`): opens every `/dev/input/event*` that is a real keyboard (has A,
  Z, Space, Enter, and its sysfs device is not under `/devices/virtual/`, which skips its own uinput keyboard and
  Steam's) **without `EVIOCGRAB`**, so keys still reach everyone. On a mapped key down/up (auto-repeat ignored)
  it presses/releases F13-F24 on its uinput keyboard (`VirtualKeyboard`; counts per virtual key, so two keyboards
  or two real keys never release early). A keyboard that's unplugged gets its held keys released. On
  `SYN_DROPPED` (the kernel lost events) it asks `EVIOCGKEY` which keys are really down and releases the rest,
  so a lost release can't leave push-to-mute stuck. One
  `select()` over: inotify (`/dev/input` CREATE/ATTRIB for hotplug, the settings folder for reload), the
  keyboards, a Unix socket. Switched off = no keyboard open and no uinput device.
- **How the service gets settings:** systemd `BindReadOnlyPaths=` shows `~/.config/linuxtweaks/keymirror` at
  `/usr/local/lib/linuxtweaks/config` (an empty root-owned dir); `ProtectHome=yes` hides the rest of /home. A
  folder, not the file, is bound, because Save replaces the file (rename) and a file bind would keep the old
  one. The service reloads on inotify `MOVED_TO keymirror.json`, so Save needs no sudo.
- **Live view:** the service sends JSON lines on `/run/linuxtweaks-keymirror/events.sock` (mode 0666): a
  status (`on`, keyboard names) on connect and on change, and `{from, to, down}` for **mapped keys only**.
  While the settings window is open, `ui_live` (a thread in the bridge) keeps the last 6 in
  `$XDG_RUNTIME_DIR/linuxtweaks-keymirror-live.json`; the page reads it every 250 ms while it's showing.
- **QML rule: never put a `Repeater` straight inside a `Kirigami.FormLayout` if its model can change.**
  FormLayout keeps references to its children; when a Repeater recreates delegates (any edit of a JS-array
  model, or `init()` after Save replacing `v`), it throws `Cannot read property 'isSection' of null` and lays
  rows out wrongly (Robin: keys "go like crazy", 2026-12-17). Wrap the Repeater in one `ColumnLayout` (that item
  carries the `FormData.label`), or give it a fixed count (`model: 6` for the hotkeys). Reproduce offscreen
  without touching Robin's focus: copy `settings.qml` with a test `Timer` that calls `win.setMap(...)` and
  `pagesT.grabToImage(...)` (grab a child item, not `contentItem`), run with `QT_QPA_PLATFORM=offscreen`.
- **Key mirror page:** Save sends `{"cmd":"save","keymirror":{enabled, maps, mod_variants, fkeys}}` →
  `ui_save` writes the settings, sets the keyboard option if `fkeys` changed, and rewrites every KDE global
  shortcut that uses one of the mapped F-keys (any app) to have the plain key plus Shift/Ctrl/Alt/Ctrl+Shift
  copies (or only the plain key when `mod_variants` is off), via `org.kde.KGlobalAccel.setForeignShortcutKeys`
  (`busctl`, signature `asa(ai)`; action id = component, action, component name, action name). "Bound now"
  lists shortcuts on F13-F24 (copies are only added to shortcuts that have the plain key, so an app's own
  Ctrl+F14 is left alone); "Watch out" lists shortcuts on a plain typing key (no Ctrl/Alt/Meta), e.g. if
  Discord registers `B` again. "Test" (`km_test`) makes a short-lived uinput keyboard **as Robin** (his login
  already has `/dev/uinput` via the `uaccess` tag from Steam's and KDE Connect's udev rules) and taps the
  virtual key after 3 s, so an app's keybind recorder gets F13 alone. "Press a key" uses QML
  `KeyEvent.nativeScanCode - 8` (XKB code = evdev code + 8; checked 2026-12-17). "Add key…" opens the same
  capture and adds the row on the first unused F-key; a real key already in the list (or F13-F24 itself) is
  refused. `ui_save` also drops duplicate real keys (first wins): the service keys its map by real key, so a
  second "B" row used to silently replace the first.

## Decisions (and why)

- **Approach A rejected (KDE's own slideshow + a symlink pool with favorites 3×).** Plasma's
  `wallpapers/image/plugin/finder/imagefinder.cpp` resolves every symlink to its target and then calls
  `images.removeDuplicates()`, so 3 links to one favorite become 1. The slideshow also has no "previous" and no
  way to ask which image is on screen, which favorite/block need. Hardlinks would avoid the dedup but not the
  rest. So approach B: our own script + systemd timer.
- **Timer, not daemon:** about 76 ms CPU and 11 MB peak per run, every 5 minutes; 0 in between.
- **QML via the system `qml` runner, not PySide/PyQt/tk:** nothing to install, KDE look (Breeze, Kirigami),
  memory only while open. kdialog was tried first for the panel; Robin found it unintuitive.
- **Hotkeys via desktop files with `X-KDE-Shortcuts`:** kglobalaccel registers them as service components after
  `kbuildsycoca6`; no editing of `kglobalshortcutsrc`. Checked 2026-12-16: none of the six combos clashes with
  another global shortcut (only Ctrl+Alt+Del and Ctrl+Alt+T are other Ctrl+Alt ones).
- **Screens named Left/Right** by x position (Left/Middle/Right for three side by side, else Screen 1, 2, …).
- **Launching the settings window as its own systemd unit** (fixed 2026-12-16; the buttons did nothing). KDE
  runs a hotkey launcher as a transient service (`app-linuxtweaks\x2dwallpaper\x2dpanel@<random>.service`).
  When the panel exits, systemd stops that unit and, with the default `KillMode=control-group`, kills every
  process left in its cgroup, so a plain child (even with `start_new_session`) died with the panel. The
  systemd.io "Desktop Environments" guide says each app should get its own `app-…` unit in `app.slice`, which is
  what `systemd-run --user` does (no install needed). A second `Window` inside the panel's `qml` process was
  rejected: the panel's `Qt.quit()` (Esc, focus loss) would close it too, and it would break the
  one-view-file-per-window protocol.
- **`QT_FORCE_STDERR_LOGGING=1`** (same fix). Under a systemd unit (`JOURNAL_STREAM` set, stderr not a
  terminal), Arch's Qt sends `console.log` to the journal instead of stderr, so no window command reached Python
  when it was opened from a hotkey. It worked from a terminal, which is why it was missed. Qt 6.12 reads this
  variable (the older `QT_LOGGING_TO_CONSOLE` is deprecated in favour of it). Check: commands showing up as
  `LT {…}` lines in `journalctl --user -u 'app-linuxtweaks*'` means they leaked to the journal.
- **Lazy thumbnails, not a thumbnail cache:** measured 86 images / 376 MB; the first 6 s of the Images page
  took 5.7 s CPU before, 2.0 s after. Using KDE's `~/.cache/thumbnails` was considered: only 35 small (128 px)
  ones existed, and making new ones needs an image decoder in Python (not stdlib) or QML writing files.
- **Black wallpaper background (`Color`)** (2026-12-16): Plasma draws transparent pixels over that colour, and
  it was unset (a light default). "Chainsaw Man - Makima bloodied in suit on red and black.png" (2048x1152 RGBA)
  has a fully transparent last row, which showed as a white bar once scaled. Black matches what Windows shows
  behind a transparent wallpaper; image files stay untouched.
- **Closing the settings window (`leave()`)** (fixed 2026-12-17: Discard, and Save in the "Save your
  changes?" box, did nothing). In Qt 6, `Qt.quit()` first closes every window; our `onClosing` refused because
  changes were still unsaved, which cancelled the quit. `leave()` sets `leaving = true` first and `onClosing`
  lets it through.
- **Key mirror: why a virtual key.** Discord (1.0.175, `discord_utils.node`) on Wayland binds keys through the
  `org.freedesktop.portal.GlobalShortcuts` portal (Activated/Deactivated, so hold works). KDE stores them as
  kglobalaccel shortcuts (component `discord`), and KWin consumes a key that is a global shortcut, so B and 7
  stopped typing. Windows Discord only listens. Discord's keycode table knows F13-F24 (`LinuxKeyCodeToKeysymName`).
- **Key mirror: F13-F24 keyboard option.** xkeyboard-config's default evdev keymap (`symbols/inet`) turns F13
  into XF86Tools, F14-F18 into Launch5-9, **F20 into XF86AudioMicMute** (KDE's mic mute!), F21-F23 into touchpad
  keys; only F19/F24 stay. So Discord asks KDE for "F13" but the key arrives as Tools. The XKB option
  `fkeys:basic_13-24` (2.49 has it) fixes that, per user in `kxkbrc`, written with `kwriteconfig6 --notify`:
  since KWin 6.5 it watches kxkbrc (KConfigWatcher) and applies it at once (KDE bug 485362; the old
  `org.kde.keyboard /Layouts reloadConfig` signal did nothing here). Verified live off→on 2026-12-17. KWin follows locale1 when kxkbrc has no `LayoutList`, so
  `set_fkeys` writes the locale1 layout/variant/model too (else options might be ignored).
  Observed 2026-12-17: with no `kxkbrc` at login, KWin (6.8.4) followed locale1 and ignored the new kxkbrc
  even after `reloadConfig` (F13 kept opening System Settings: `systemsettings.desktop` is bound to Tools).
  That was with the old signal and no `--notify`; a log out/in fixed it. `fkeys_live()` checks
  what KWin really sends (`xkbcli dump-keymap-wayland`, `key <FK13>`; no focus needed) and the page warns.
- **Key mirror: Shift/Ctrl/Alt copies.** KDE only fires a shortcut when the modifiers match exactly; in games
  B is often pressed while Shift/Ctrl is held. Modifiers are seat-wide in KWin (a virtual keyboard can't
  "unpress" a real Shift), so the fix is extra keys on the app's shortcut (KDE has no "ignore modifiers"
  option: bug 465867, open). Held portal shortcuts used to get Deactivated when *any* key was released (bug
  484525, fixed in Plasma 6.8.4, which Robin has), which would have broken push-to-mute while typing/moving.
- **Key mirror: rights.** Robin is not in `input` (then every program he runs could read all keys; same reason
  the Vice clipper was rejected). The service runs as the static system user `linuxtweaks-keymirror`
  (sysusers.d; `m … input`), and a udev rule gives its group `/dev/uinput`. The rule also runs `setfacl -m
  g:linuxtweaks-keymirror:rw`: `/dev/uinput` has an ACL (logind `uaccess` for Robin), and with an ACL present
  udev's `MODE=0660` only sets the ACL mask while the `group::` entry stays `---` (first install failed with EACCES). Static user, not `DynamicUser=`,
  because the udev rule needs a group name that always exists. Code runs from a root-owned copy with
  `python3 -I -B` (no user site, no env, no `.pyc` writes). Hardening: `CapabilityBoundingSet=` (none),
  `DevicePolicy=closed` + `DeviceAllow=char-input r` + `/dev/uinput w`, `ProtectSystem=strict`, `ProtectHome=yes`,
  `PrivateNetwork`, `RestrictAddressFamilies=AF_UNIX`, `MemoryDenyWriteExecute`, `SystemCallFilter=@system-service
  ~@privileged @resources`, and the rest in `keymirror-install.sh`. Not `PrivateUsers=` (would unmap the `input`
  group). stdlib only (`struct`, `fcntl.ioctl`, `select`, `ctypes` for inotify); `python-evdev` wasn't needed.
- **Defaults** come from Robin's Windows `settings.json` (5 min, weight 3, fill/crop, three folders), except
  `pause_fullscreen` = true because Robin listed "fullscreen window" as a pause reason for Linux.

## How to work on it (Claude Code notes)

- **The Bash tool runs in a sandbox** (Ubuntu userland, no Plasma tools in PATH). The home folder is shared, but
  run anything that needs the real system through the user manager:
  `systemd-run --user --quiet --wait --pipe sh -c '…'`. Pass a shell (`sh -c`): calling some binaries directly
  that way failed with "Failed to find executable" (kbuildsycoca6).
- After changing hotkey launchers: edit `install.sh` and rerun it via `systemd-run --user --quiet --wait --pipe sh -c '…/install.sh'` (it runs `kbuildsycoca6`), then
  check with `qdbus6 --literal org.kde.kglobalaccel /component/linuxtweaks_wallpaper_next_desktop org.kde.kglobalaccel.Component.allShortcutInfos`
  (Qt key codes: Ctrl 0x04000000, Alt 0x08000000, Right 0x01000014).
- After changing the timer/service: `systemctl --user daemon-reload` (works from the sandbox).
- Test commands on the host: `systemd-run --user --quiet --wait --pipe python3 ~/Projects/LinuxTweaks/wallpaper.py next`.
  Import functions for checks: `python3 -c 'import sys; sys.path.insert(0, "/home/robin/Projects/LinuxTweaks"); import wallpaper; …'`.
- Read what Plasma shows: `evaluateScript` with `d.readConfig("Image")` per desktop.
- **Screenshots of the windows:** `spectacle -b -n -f -o <file>` captures the **whole desktop, including Robin's
  private apps (Discord etc.)**. Only ever crop to our own window (get its `frameGeometry` from a KWin script,
  crop with PIL on the host, delete the full shot at once) and delete test images afterwards.
  A test window opened from `systemd-run` may close at once if it gets and then loses focus (that's the
  intended "click elsewhere closes" behaviour); run it with `timeout N` in the background and shoot meanwhile.
- After testing, put state back (favorites, blocked list, wallpaper, timer interval). Back up `state.json` before
  tests that change marks.
- **Never open a test window that takes keyboard focus while Robin may be typing** (2026-12-17: a QML key-test
  window caught a few of his keys). Test Key mirror with the service/socket (see the dry test idea: import
  `keymirror`, point `CONF_SEEN_BY_SERVICE` at `CONF_DIR` and `SOCKET` at `$XDG_RUNTIME_DIR`, run `Mirror` as
  Robin: uinput works, keyboards are skipped with EACCES) or ask Robin to press keys himself.
- Key mirror service checks: `systemctl status linuxtweaks-keymirror`, `journalctl -u linuxtweaks-keymirror`
  (logs on/off and keyboard names, never keys), CPU: `systemctl show linuxtweaks-keymirror -p CPUUsageNSec`.
- Don't `rm -rf` directories in one go; Claude Code's safety check blocks it. Remove files by name.

## Git

- Remote `origin` = https://github.com/RobinMiljoen/LinuxTweaks.git, branch `main`. Robin asked to push straight
  to `main` (2026-12-16); for later work, ask before pushing unless Robin says so again.
- Not in git: settings, state, the generated units and launchers (all outside this folder), `__pycache__`.
- Never commit screenshots or image files (`.gitignore` covers images).

## History

- 2026-12-16: built as "wpp" in `~/.local/share/wpp`, then renamed to LinuxTweaks and moved to
  `~/Projects/LinuxTweaks` (script `wallpaper.py`, settings/state under `linuxtweaks`, units and launchers
  `linuxtweaks-wallpaper-*`). The image folder is still `~/Pictures/wppimgs` (Robin's own folder name).
- 2026-12-17: Key mirror added. KDE had Discord's portal shortcuts on B and 7 (Push to Mute, Toggle Mute); they
  were removed by hand before (backup `~/Desktop/LinuxSwitch/apps/kglobalshortcutsrc.bak-discord-keys`).
  `kxkbrc` created with the F13-F24 option. Robin installed the service and confirmed the same day: B types
  normally and holds Discord's Push to Mute (F13), Numpad 7 toggles mute (F14), also in a game; the tab works.
  Robin's keys: B (48) → F13, **Numpad 7 (71)** → F14 (the code's `DEFAULTS` still say 7 (8); they only matter
  for a fresh settings file). Changed outside this folder: `~/.config/kxkbrc` (new), Discord's two KDE
  shortcuts in `~/.config/kglobalshortcutsrc` (`[discord]`: F13/F14 plus Shift/Ctrl/Alt/Ctrl+Shift copies,
  written by `ui_save`), and the root files from `keymirror-install.sh`. The uninstall script only removes the
  root files; kxkbrc, the Discord shortcuts and `~/.config/linuxtweaks/keymirror` stay (README says how).

## Not ported / ideas for later

- Not built: drag-a-box selection on the Images page; the panel opening at the mouse (Wayland doesn't let apps
  place windows); fade (Plasma has its own transition); Windows' JPEG-quality fix (not needed on Linux).
- The other WindowsTweaks tweaks (volume lock, taskbar watchdog, color picker, folder sorter) are not ported.
- Key mirror ideas: a launcher/hotkey for `wallpaper.py settings keys`; more virtual keys (F13-F24 = 12).
- Untested on real hardware events: a real game or fullscreen app during a `tick` (simulated with a
  `SteamGameId` process). Robin tested the windows from the hotkey on 2026-12-16 (Settings… and Manage
  images… open and reopen, Save writes settings.json, favorite/unfavorite works).
- **Testing tips learned:** run the windows via `systemd-run --user` *without* a terminal on stderr to match the
  hotkey (with `--pipe` from a terminal Qt logs to stderr and hides the journald problem). When cropping
  screenshots, select our window by its exact pid, never by caption or class alone.
- The windows show Qt's default window icon (the `qml` runner sets no desktop file name).
- A game that wasn't launched by Steam and lives outside `GAME_DIRS` isn't detected unless it's fullscreen
  (Windows used its own game list for that; Linux has no equivalent).
