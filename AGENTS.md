# LinuxTweaks - guide for AI agents

Read this first. README.md has the user-facing details (keys, windows, where files are). This file says what
the project is for, how it works, why it's built this way, and how to work on it safely.

## Purpose

**LinuxTweaks** is the Linux counterpart of Robin's Windows tray app *WindowsTweaks*: small tweaks that fix
annoyances or add features in a lightweight way. Repo: <https://github.com/RobinMiljoen/LinuxTweaks> (branch `main`),
checked out at `~/Projects/LinuxTweaks`, and it runs straight from there. Current tweaks: **Wallpaper** (a port of
WindowsTweaks' Wallpaper tweak). New tweaks get their own script next to `wallpaper.py` and their own section in
README.md and here; shared names use the `linuxtweaks` prefix (`linuxtweaks-<tweak>` for units and launchers). Owner: Robin, who is
learning Linux: explain each step briefly in plain words. Machine: CachyOS, KDE Plasma 6, **Wayland**, AMD RX 7700 XT,
gaming PC, two screens (2560x1440 left, 1920x1080 right).

The Windows source is on the mounted Windows drive: `/run/media/robin/A0629E99629E73AE/WindowsTweaks`
(`src/Rotator.cs`, `src/GameCheck.cs`, `src/Config.cs`, `README.md`, `AGENTS.md`, `app/state.json`).
**That drive is read-only for us: never write to it.**

## What Robin wants (rules)

1. **Lowest possible footprint, must not hurt gaming.** No always-running daemon. 0% CPU idle. Work happens in
   short runs (timer, hotkey) or while a window is open. The timer service runs at Nice=19, idle CPU and IO class.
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
| `settings.qml` | Settings window: "Wallpaper" page (Kirigami FormLayout) and "Images" page (thumbnail grid). |
| `active.js` | One-off KWin script: prints `LT {pid, cls, full, x, y}` for the active window and mouse. |
| `README.md` | For Robin. |
| `install.sh` / `uninstall.sh` | Write (or remove) the timer units and hotkey launchers below, pointing at this folder. Run again after moving the folder or changing hotkey defaults. Uninstall keeps settings and state. |
| `~/.config/linuxtweaks/settings.json` | Settings; missing keys fall back to `DEFAULTS` in `wallpaper.py`. |
| `~/.local/state/linuxtweaks/state.json` | `bag`, `seen`, `history` (list of frames, one path per Plasma screen), `index`, `favorites`, `blocked` (file names), `paused`, `changed` (epoch of last change). |
| `~/.config/systemd/user/linuxtweaks-wallpaper.{timer,service}` | Timer every 5 min (`OnStartupSec`/`OnUnitActiveSec`), oneshot `wallpaper.py tick`. An interval other than 5 is written as a drop-in `linuxtweaks-wallpaper.timer.d/interval.conf` by `save_settings`. Written by `install.sh`. |
| `~/.local/share/applications/linuxtweaks-wallpaper-{next,prev,pause,fav,block,panel}.desktop` | Hotkeys via `X-KDE-Shortcuts=`; kglobalaccel component `/component/linuxtweaks_wallpaper_<cmd>_desktop`. Written by `install.sh`. |

Commands: `wallpaper.py tick | next | prev | pause | fav [screen] | block [screen] | panel | settings [images]`.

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

## Not ported / ideas for later

- Not built: drag-a-box selection on the Images page; the panel opening at the mouse (Wayland doesn't let apps
  place windows); fade (Plasma has its own transition); Windows' JPEG-quality fix (not needed on Linux).
- The other WindowsTweaks tweaks (volume lock, taskbar watchdog, color picker, folder sorter) are not ported.
- Untested on real hardware events: a real game or fullscreen app during a `tick` (simulated with a
  `SteamGameId` process). Robin tested the windows from the hotkey on 2026-12-16 (Settings… and Manage
  images… open and reopen, Save writes settings.json, favorite/unfavorite works).
- **Testing tips learned:** run the windows via `systemd-run --user` *without* a terminal on stderr to match the
  hotkey (with `--pipe` from a terminal Qt logs to stderr and hides the journald problem). When cropping
  screenshots, select our window by its exact pid, never by caption or class alone.
- The windows show Qt's default window icon (the `qml` runner sets no desktop file name).
- A game that wasn't launched by Steam and lives outside `GAME_DIRS` isn't detected unless it's fullscreen
  (Windows used its own game list for that; Linux has no equivalent).
