# LinuxTweaks

Small, lightweight tweaks for CachyOS with KDE Plasma 6 on Wayland: the Linux counterpart of WindowsTweaks.
Each tweak does its work in short runs (a timer, a hotkey, a window you open) and **nothing keeps running** in
between: 0 MB memory and 0% CPU while idle. The one exception is Key mirror, which has to see your key presses
as they happen; it sleeps until a key comes in (0% CPU while idle). Nothing has to be installed: it only uses what CachyOS and Plasma
already have (python3, qdbus6, Qt's qml runner, systemd).

Tweaks so far:
- **Wallpaper**: rotates wallpapers with favorites, blocks, hotkeys, a quick panel and a settings window.
- **Key mirror**: a key like B also presses a virtual key like F13, so Discord (or any app) can use F13 as a
  global keybind while B keeps typing a b everywhere.

Source: <https://github.com/RobinMiljoen/LinuxTweaks>. It runs straight from this folder (`~/Projects/LinuxTweaks`).

## Wallpaper

It changes the wallpaper on each screen every few minutes. Every image shows once per round before any image
repeats, and favorites come up 3× as often. Blocked images never show. It waits while a game or a fullscreen
app is in front. A systemd timer starts `wallpaper.py` every 5 minutes; it changes the wallpaper (if one is due)
and exits after about 0.1 s.

| Key | Does |
|---|---|
| Ctrl+Alt+Right | Next wallpaper |
| Ctrl+Alt+Left | Previous wallpaper (the last 200 are remembered) |
| Ctrl+Alt+P | Pause / resume the timer |
| Ctrl+Alt+F | Favorite on/off: the image on the screen under the mouse |
| Ctrl+Alt+B | Block: the image on the screen under the mouse (the file stays where it is) |
| Ctrl+Alt+Space | Quick panel |

Change the keys in System Settings → Shortcuts (search "LinuxTweaks"), or from the settings window.

- **Quick panel:** Previous / Pause / Next, then one card per screen (Left / Right) with a thumbnail, the
  image name, ♥ (pink when it's a favorite) and Block. Blocking a favorite asks "Sure?" first. Click a
  thumbnail to open the image. Drag the title row to move the panel. Esc or a click elsewhere closes it.
  At the bottom: **Manage images…** and **Settings…** (they open the settings window; only one can be open at
  a time, and a second click just shows a note that it's already open).
- **Settings window, Wallpaper page:** timer on/off and interval, all images or favorites only, how often
  favorites come up (1×, 2×, 3×, 5×), fit (Plasma's "Scaled and cropped" by default), pause while a game is in
  front and/or while another app is fullscreen, the folders (untick one to skip it for now), include
  subfolders, and your current hotkeys.
- **Settings window, Images page:** every image as a thumbnail, grouped Favorites / Normal / Blocked. Search by
  name, filter, select with click, Ctrl+click, Shift+click or Ctrl+A, then ♥ Favorite / Block (the buttons
  turn into Unfavorite / Unblock when everything you selected is already marked). Right-click for more,
  double-click opens the image. Thumbnails load as you scroll to them, so the page opens quickly and big
  folders cost little.
- Nothing in the settings window applies until **Save**. Closing with unsaved changes asks first.
- Favorites and blocks are kept by **file name** (upper/lower case doesn't matter), so a file you move to
  another folder keeps its mark. Image files are only ever read: never moved, renamed or deleted.

### Pause while you're busy

Only checked when a timed change is due (hotkeys always work):
- **Games:** the window in front runs from `steamapps/common` (Steam and Proton), Heroic or Lutris, or Steam
  started it, or gamemode is on.
- **Other fullscreen apps:** any fullscreen window in front (a video, a presentation).

When it waits, it tries again at the next timer run.

## Key mirror

**The problem:** on KDE Wayland, Discord gets global keybinds through KDE's Global Shortcuts, and KDE *takes*
a key once it's a shortcut. With Push to Mute on B, no app (games included) got a b anymore. On Windows,
Discord only listens.

**The fix:** a small service listens to your keyboard (without taking anything away from it). When you press
a key from your list, it also presses a virtual key on a virtual keyboard (B → F13, Numpad 7 → F14), and lets go
when you let go, so holding works. You give Discord the virtual key; nobody ever types F13, so nothing is lost.
Works for any app that has global shortcuts, not just Discord.

**Set it up (once):**
1. Install the service (asks for your sudo password; it explains each step as it goes):
   ```bash
   sudo ~/Projects/LinuxTweaks/keymirror-install.sh
   ```
2. Open the settings window (quick panel → Settings…), tab **Key mirror**. Check that "Service: Running" is
   green, the keys are right (B → F13, Numpad 7 → F14), and "Let apps see F13–F24 as F13–F24" is ticked. Save.
3. In Discord → Settings → Keybinds, add Push to Mute, click the keybind box, then in LinuxTweaks click
   **Test** next to B → F13 and click back into Discord's box within 3 seconds: it records F13. (Pressing B
   itself would record "B + F13".) Same for Toggle Mute with Numpad 7 → F14.
4. Reopen the settings window: "Bound now" shows Discord's shortcuts. Save once more so they also work while
   Shift, Ctrl or Alt is held (sprinting or crouching in a game).

**The Key mirror tab:** on/off switch (off = it reads no keyboard at all), service status, your keys (click
the real key and press a new one; pick the virtual key from the list; − removes; **Add key…** asks you to
press the key and gives it the first free F-key; a key can only be in the list once), **Live**
(shows each mapped key as it fires, while the window is open), which apps use F13–F24, and a red warning if an
app ever puts a shortcut on a normal typing key again (like Discord's old B and 7).

**Is it safe?** You are *not* added to the `input` group (that would let every program you run read all your
keys). Only the service may read keyboards: it runs as its own system user `linuxtweaks-keymirror`, from a
copy of the code that only root can change (`/usr/local/lib/linuxtweaks/keymirror.py`). systemd locks it
down: no network, no root powers, can't write anywhere, sees only your Key mirror settings folder and nothing
else of your home, and may open only keyboards (read) and the virtual keyboard device. It never logs which
keys you press. The Live view only ever hears the keys in your list.

**The F13–F24 option:** KDE's default keymap turns F13 into a "Tools" key, F20 into Microphone mute and so on,
so an app waiting for F13 would never get it. The tick box sets KDE's keyboard option "Use F13-F24 as usual
function keys" (also in System Settings → Keyboard → Key Bindings). It created `~/.config/kxkbrc`.

**Check it's light:**
```bash
systemctl show linuxtweaks-keymirror -p CPUUsageNSec -p MemoryCurrent
```
```bash
journalctl -u linuxtweaks-keymirror -n 20
```

**Turn it off:** the switch in the tab (Save). **Remove it** (keeps your key list in `~/.config/linuxtweaks/keymirror`):
```bash
sudo ~/Projects/LinuxTweaks/keymirror-uninstall.sh
```
The uninstall script only removes what it installed (the service, its user, the udev rule, the code copy).
These stay until you change them yourself: your key list (`~/.config/linuxtweaks/keymirror`), the F13–F24
keyboard option (`~/.config/kxkbrc`), and Discord's shortcuts in KDE (F13/F14 plus the Shift/Ctrl/Alt copies;
change them in Discord → Keybinds or System Settings → Shortcuts → Discord, since Discord would still wait for F13). To drop the F13–F24
option, remove `~/.config/kxkbrc` (or untick it in System Settings). After uninstalling, `/dev/uinput` may keep the
service's group until the next reboot (harmless).

## Where things are

| What | Where |
|---|---|
| The code (this folder) | `~/Projects/LinuxTweaks` |
| Wallpaper script | `wallpaper.py` |
| Quick panel / settings window | `panel.qml`, `settings.qml` |
| KWin helper (which window is in front, where the mouse is) | `active.js` |
| The images (you manage these; LinuxTweaks only reads them) | `~/Pictures/wppimgs/{algemeen,discreet,favoriet}` |
| Settings | `~/.config/linuxtweaks/settings.json` |
| Favorites, blocks, shuffle bag, history, paused | `~/.local/state/linuxtweaks/state.json` |
| Timer | `~/.config/systemd/user/linuxtweaks-wallpaper.{timer,service}` |
| Hotkeys | `~/.local/share/applications/linuxtweaks-wallpaper-*.desktop` |
| Key mirror code (yours / the copy the service runs) | `keymirror.py` / `/usr/local/lib/linuxtweaks/keymirror.py` |
| Key mirror keys | `~/.config/linuxtweaks/keymirror/keymirror.json` |
| Key mirror service | `/etc/systemd/system/linuxtweaks-keymirror.service` (+ a udev rule and system user, see the install script) |

Settings, state, the timer and the hotkey files live outside this folder and are not in git (they're per
machine). The originals of the images are still on the Windows drive under `Users/Robin/OneDrive/wppimgs`.

## Checking that it's light

When the next change is due:
```bash
systemctl --user list-timers linuxtweaks-wallpaper.timer
```
CPU time (nanoseconds) and peak memory of the last run (about 35-75 ms and 10-11 MB when measured):
```bash
systemctl --user show linuxtweaks-wallpaper.service -p CPUUsageNSec -p MemoryPeak
```
Recent runs and errors:
```bash
journalctl --user -u linuxtweaks-wallpaper.service -n 20
```
Nothing stays running (no output = nothing running):
```bash
pgrep -af 'wallpaper.py|bin/qml'
```

The quick panel and settings window use memory only while open (roughly 180 MB and 285 MB as shown by
`ps`; much of that is Qt/KDE libraries Plasma has loaded already).

## Turning it off / removing it

Stop the timer (hotkeys still work):
```bash
systemctl --user disable --now linuxtweaks-wallpaper.timer
```
Remove the timer, hotkeys, settings and state (your images and this folder are not touched; the wallpaper
that's showing stays):
```bash
systemctl --user disable --now linuxtweaks-wallpaper.timer; rm ~/.config/systemd/user/linuxtweaks-wallpaper.{timer,service} ~/.local/share/applications/linuxtweaks-wallpaper-*.desktop; rm -r ~/.config/linuxtweaks ~/.local/state/linuxtweaks
```
