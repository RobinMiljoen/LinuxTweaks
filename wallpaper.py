#!/usr/bin/env python3
"""LinuxTweaks - Wallpaper: a tiny wallpaper rotator for KDE Plasma, ported from WindowsTweaks' Rotator.cs.

Nothing keeps running. A systemd timer runs "wallpaper.py tick" every few minutes, and the
hotkeys run "wallpaper.py next|prev|pause|fav|block|panel". Each run reads the state file,
does one thing, saves and exits. "panel" and "settings" open a small Qt window
(panel.qml, settings.qml) that lives only while it's open.

Shuffle bag: every image shows once per round, in random order, before any repeats.
Favorites get extra places per round. Favorites and blocks are kept by file name (any case),
so moving a file to another folder keeps its mark. Image files are only ever read.
"""
import fcntl, json, os, random, re, subprocess, sys, time
from pathlib import Path

HOME = Path.home()
HERE = Path(__file__).resolve().parent
STATE = HOME / ".local/state/linuxtweaks/state.json"
SETTINGS = HOME / ".config/linuxtweaks/settings.json"
TIMER_DROPIN = HOME / ".config/systemd/user/linuxtweaks-wallpaper.timer.d/interval.conf"
QML = "/usr/lib/qt6/bin/qml"
EXTS = {".jpg", ".jpeg", ".jfif", ".png", ".bmp", ".webp", ".tif", ".tiff"}
SKIPPED_FOLDERS = {"new", "_review"}   # downloads and files to review: never wallpaper material
MAX_HISTORY = 200
FILL_MODES = {"crop": 2, "fit": 1, "stretch": 0, "center": 6, "tile": 3}  # Plasma's FillMode numbers
# A window whose program lives in one of these folders counts as a game (like GameCheck.cs).
GAME_DIRS = ("/steamapps/common/", "/Games/Heroic/", "/Games/lutris/", "/.local/share/lutris/")
HOTKEYS = [("next", "Next"), ("prev", "Previous"), ("pause", "Pause/Resume"),
           ("fav", "Favorite on/off"), ("block", "Block"), ("panel", "Quick panel")]

DEFAULTS = {
    "enabled": True,                 # change the wallpaper on a timer
    "interval": 5,                   # minutes
    "folders": [str(HOME / "Pictures/wppimgs" / d) for d in ("algemeen", "discreet", "favoriet")],
    "folders_off": [],               # in the list, but skipped for now
    "subfolders": False,
    "favorites_only": False,
    "fav_weight": 3,                 # a favorite shows this many times per round (1-5)
    "fill": "crop",
    "pause_games": True,             # a game is in front (or gamemode is on)
    "pause_fullscreen": True,        # any other fullscreen window is in front
}

def settings():
    try:
        return {**DEFAULTS, **json.loads(SETTINGS.read_text())}
    except (OSError, ValueError):
        return dict(DEFAULTS)

CFG = settings()


# ---------- talking to KDE ----------

def qdbus(*args):
    r = subprocess.run(["qdbus6", *args], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ""

def plasma(script):
    """Runs a Plasma desktop script (the same thing plasma-apply-wallpaperimage does)."""
    return qdbus("org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell.evaluateScript", script)

def screens():
    """[(x, y, w, h)] per Plasma screen number."""
    out = plasma("var r=[];desktops().forEach(function(d){if(d.screen>=0){var g=screenGeometry(d.screen);"
                 "r[d.screen]=[g.x,g.y,g.width,g.height]}});print(JSON.stringify(r))")
    return [g or [0, 0, 0, 0] for g in json.loads(out or "[[0,0,0,0]]")]

def apply(frame):
    plasma("var f=%s;desktops().forEach(function(d){if(d.screen<0||!f[d.screen])return;"
           "if(d.wallpaperPlugin!='org.kde.image')d.wallpaperPlugin='org.kde.image';"
           "d.currentConfigGroup=['Wallpaper','org.kde.image','General'];"
           "d.writeConfig('FillMode',%d);d.writeConfig('Color','#000000');"  # black behind transparent pixels
           "d.writeConfig('Image','file://'+f[d.screen])})"
           % (json.dumps(frame), FILL_MODES.get(CFG["fill"], 2)))

def kwin_info():
    """Active window (pid, fullscreen) and mouse position, via a one-off KWin script.
    The script's print() lands in KWin's journal, so we read it back from there."""
    since = time.time()
    sid = qdbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting.loadScript", str(HERE / "active.js"), "linuxtweaks")
    qdbus("org.kde.KWin", f"/Scripting/Script{sid}", "org.kde.kwin.Script.run")
    qdbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting.unloadScript", "linuxtweaks")
    for _ in range(20):  # the journal can lag a few ms behind
        out = subprocess.run(["journalctl", "--user", "-u", "plasma-kwin_wayland", f"--since=@{since:.3f}",
                              "-o", "cat", "--no-pager"], capture_output=True, text=True).stdout
        lines = [l for l in out.splitlines() if l.startswith("LT ")]
        if lines:
            return json.loads(lines[-1][3:])
        time.sleep(0.05)
    return {}

QUIET = False  # the panel shows the result itself, so no notification then

def notify(text):
    if not QUIET:
        subprocess.run(["notify-send", "-a", "LinuxTweaks", "-t", "2000", "-h", "boolean:transient:true", text])

def hotkeys():
    """[(label, keys)] as KDE has them now (you can change them in System Settings)."""
    out = []
    for cmd, label in HOTKEYS:
        info = qdbus("--literal", "org.kde.kglobalaccel", f"/component/linuxtweaks_wallpaper_{cmd}_desktop",
                     "org.kde.kglobalaccel.Component.allShortcutInfos")
        m = re.search(r"ai \{([^}]*)\}", info)
        codes = [int(c) for c in m.group(1).split(", ") if c] if m else []
        out.append([label, ", ".join(key_name(c) for c in codes) or "none"])
    return out

def key_name(code):
    mods = [n for bit, n in ((0x04000000, "Ctrl"), (0x08000000, "Alt"), (0x02000000, "Shift"), (0x10000000, "Meta")) if code & bit]
    k = code & 0x01FFFFFF
    special = {0x20: "Space", 0x01000012: "Left", 0x01000014: "Right", 0x01000013: "Up", 0x01000015: "Down"}
    return "+".join(mods + [special.get(k, chr(k) if 0x20 < k < 0x7F else hex(k))])


# ---------- game check (only made when a timed change is due) ----------

def is_game(pid):
    """Same idea as GameCheck.cs: the program sits in a game folder, or Steam started it."""
    try:
        exe = os.readlink(f"/proc/{pid}/exe")
        cmd = Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ").decode(errors="ignore")
        env = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
    except OSError:
        return False
    if any(d in exe or d in cmd for d in GAME_DIRS):
        return True
    return any(e.startswith(b"SteamGameId=") and e != b"SteamGameId=0" for e in env)

def busy():
    """True while you're busy: a game or (if switched on) another fullscreen window in front."""
    if CFG["pause_games"] and qdbus("com.feralinteractive.GameMode", "/com/feralinteractive/GameMode",
                                    "com.feralinteractive.GameMode.ClientCount") not in ("", "0"):
        return True
    if not (CFG["pause_games"] or CFG["pause_fullscreen"]):
        return False
    w = kwin_info()
    game = w.get("pid", 0) > 0 and is_game(w["pid"])
    return (CFG["pause_games"] and game) or (CFG["pause_fullscreen"] and bool(w.get("full")))


# ---------- the shuffle bag (Rotator.cs) ----------

def load():
    try:
        s = json.loads(STATE.read_text())
    except (OSError, ValueError):
        s = {}
    for k, v in (("bag", []), ("seen", []), ("history", []), ("index", -1), ("favorites", []),
                 ("blocked", []), ("paused", False), ("changed", 0)):
        s.setdefault(k, v)
    return s

def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=1, ensure_ascii=False))
    tmp.replace(path)  # never leaves a half-written file

def save(s): write_json(STATE, s)

def name(p): return os.path.basename(p).lower()
def is_fav(s, p): return name(p) in {n.lower() for n in s["favorites"]}
def is_blocked(s, p): return name(p) in {n.lower() for n in s["blocked"]}

def all_images(folders):
    """Every image in the given folders, blocked ones included."""
    found = []
    for folder in folders:
        for root, dirs, files in os.walk(folder):
            dirs[:] = [] if not CFG["subfolders"] else [d for d in dirs if d.lower() not in SKIPPED_FOLDERS]
            found += [os.path.join(root, f) for f in sorted(files) if os.path.splitext(f)[1].lower() in EXTS]
    return found

def scan(s):
    """Images in rotation. New ones go into the bag at a random place; gone ones drop out."""
    on = [f for f in CFG["folders"] if f not in CFG["folders_off"]]
    files = [f for f in all_images(on) if not is_blocked(s, f)]
    if CFG["favorites_only"] and any(is_fav(s, f) for f in files):
        files = [f for f in files if is_fav(s, f)]
    found = set(files)
    s["bag"] = [p for p in s["bag"] if p in found]
    s["seen"] = [p for p in s["seen"] if p in found]
    known = set(s["bag"]) | set(s["seen"])
    if not known:  # first run: start a proper round, favorites included
        refill(s, files)
        return files
    for f in files:
        if f not in known:
            s["bag"].insert(random.randint(0, len(s["bag"])), f)
    return files

def refill(s, files):
    """A new round: everything once, shuffled, plus extra copies of favorites spread out."""
    bag = random.sample(files, len(files))
    weight = 1 if CFG["favorites_only"] else max(1, min(5, CFG["fav_weight"]))
    if weight > 1 and len(bag) > 1:
        for fav in [f for f in files if is_fav(s, f)]:
            for k in range(1, weight):
                seg = len(bag) // weight
                bag.insert(random.randint(k * seg, min(len(bag), (k + 1) * seg)), fav)
    s["bag"], s["seen"] = bag, []

def pop(s, files, exclude):
    if not files:
        return ""
    for _ in range(2):
        for i, p in enumerate(s["bag"]):
            if p not in exclude and os.path.isfile(p) and not is_blocked(s, p):
                s["seen"].append(s["bag"].pop(i))
                return p
        refill(s, files)
    return random.choice(files)  # fewer images than screens

def current(s):
    return s["history"][s["index"]] if 0 <= s["index"] < len(s["history"]) else None

def resolve(s, n, files):
    """The current frame, fixed up for the number of screens and deleted/blocked files."""
    frame = (current(s) + [""] * n)[:max(n, len(current(s)))]
    exclude = set(frame)
    for i, p in enumerate(frame):
        if not p or not os.path.isfile(p) or is_blocked(s, p):
            frame[i] = pop(s, files, exclude)
            exclude.add(frame[i])
    s["history"][s["index"]] = frame
    return frame

def next_frame(s, n):
    files = scan(s)
    if s["index"] < len(s["history"]) - 1:  # went back earlier: replay forward first
        s["index"] += 1
        return resolve(s, n, files)
    if not files:
        return None
    exclude = set(current(s) or [])
    frame = []
    for _ in range(n):
        frame.append(pop(s, files, exclude))
        exclude.add(frame[-1])
    s["history"] = (s["history"] + [frame])[-MAX_HISTORY:]
    s["index"] = len(s["history"]) - 1
    return frame

def screen_under_mouse(geoms):
    w = kwin_info()
    for i, (x, y, gw, gh) in enumerate(geoms):
        if x <= w.get("x", -1) < x + gw and y <= w.get("y", -1) < y + gh:
            return i
    return 0


# ---------- commands ----------

def main(cmd, screen=None, data=None):
    with open(STATE.with_suffix(".lock"), "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)  # a hotkey and the timer never write at the same time
        s = load()
        geoms = screens()
        n = len(geoms)
        frame = None

        if cmd == "tick":
            if not CFG["enabled"] or s["paused"] or time.time() - s["changed"] < CFG["interval"] * 60 - 30 or busy():
                return
            frame = next_frame(s, n)
        elif cmd == "next":
            frame = next_frame(s, n)
        elif cmd == "prev":
            if s["index"] <= 0:
                return notify("No earlier wallpaper")
            s["index"] -= 1
            frame = resolve(s, n, scan(s))
        elif cmd == "pause":
            s["paused"] = not s["paused"]
            notify("Wallpaper paused" if s["paused"] else "Wallpaper resumed")
        elif cmd in ("fav", "block"):
            cur = current(s)
            i = screen if screen is not None else screen_under_mouse(geoms)
            if not cur or i >= len(cur) or not cur[i]:
                return notify("No wallpaper of mine on this screen yet")
            nm = os.path.basename(cur[i])
            was_fav = is_fav(s, nm)
            s["favorites"] = [f for f in s["favorites"] if f.lower() != nm.lower()]
            s["blocked"] = [f for f in s["blocked"] if f.lower() != nm.lower()]
            if cmd == "block":
                s["blocked"].append(nm)
                frame = resolve(s, n, scan(s))
                notify(f"Blocked: {nm}")
            elif was_fav:
                notify(f"No longer a favorite: {nm}")
            else:
                s["favorites"].append(nm)
                notify(f"♥ Favorite: {nm}")
        elif cmd == "marks":  # Save in the Images page: both lists at once; a favorite wins
            s["favorites"] = list(dict.fromkeys(data["favorites"]))
            favs = {f.lower() for f in s["favorites"]}
            s["blocked"] = [b for b in dict.fromkeys(data["blocked"]) if b.lower() not in favs]
            if current(s):
                old = list(current(s))
                frame = resolve(s, n, scan(s))  # a just-blocked image leaves the screen
                frame = frame if frame != old else None
        else:
            sys.exit("usage: wallpaper.py tick|next|prev|pause|panel|settings|fav [screen]|block [screen]")

        if frame:
            apply(frame)
            s["changed"] = time.time()
        save(s)


# ---------- the windows (panel.qml, settings.qml) ----------

def save_settings(new):
    """Writes settings.json and brings the timer in line with it."""
    global CFG
    old, CFG = CFG, {**DEFAULTS, **new}
    write_json(SETTINGS, CFG)
    ctl = lambda *a: subprocess.run(["systemctl", "--user", *a], capture_output=True)
    if CFG["interval"] != old["interval"]:
        m = CFG["interval"]
        TIMER_DROPIN.parent.mkdir(parents=True, exist_ok=True)
        TIMER_DROPIN.write_text(f"[Timer]\nOnStartupSec=\nOnStartupSec={m}min\nOnUnitActiveSec=\nOnUnitActiveSec={m}min\n")
        ctl("daemon-reload")
        if CFG["enabled"]:
            ctl("restart", "linuxtweaks-wallpaper.timer")
    if CFG["enabled"] != old["enabled"]:
        ctl("enable" if CFG["enabled"] else "disable", "--now", "linuxtweaks-wallpaper.timer")
    if CFG["fill"] != old["fill"]:
        s = load()
        if current(s):
            apply(current(s))

def view(which):
    """What the window shows. It re-reads this file after each command."""
    s = load()
    cur = current(s) or []
    geoms = screens()
    side = sorted(range(len(geoms)), key=lambda i: (geoms[i][1], geoms[i][0]))
    labels = (["Left", "Right"] if len(geoms) == 2 else ["Left", "Middle", "Right"]) \
        if len(geoms) in (2, 3) and len({g[1] for g in geoms}) == 1 else [f"Screen {i + 1}" for i in side]
    v = {"rev": time.time_ns(), "paused": s["paused"], "enabled": CFG["enabled"], "interval": CFG["interval"],
         "screens": [{"screen": i, "label": labels[k], "path": cur[i] if i < len(cur) else "",
                      "fav": i < len(cur) and bool(cur[i]) and is_fav(s, cur[i])} for k, i in enumerate(side)]}
    if which == "settings":
        v["settings"] = CFG
        v["favorites"], v["blocked"] = s["favorites"], s["blocked"]  # also names not in any folder
        v["hotkeys"] = hotkeys()
        import keymirror  # the Key mirror tweak shares this window (imported here: the timer never needs it)
        v["keymirror"] = keymirror.ui_view(Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "linuxtweaks-keymirror-live.json")
        v["images"] = [{"path": p, "name": os.path.basename(p), "folder": os.path.basename(os.path.dirname(p)),
                        "mark": "fav" if is_fav(s, p) else "blocked" if is_blocked(s, p) else "normal"}
                       for p in all_images(CFG["folders"])]
    return v

def open_settings(page=""):
    """Starts the settings window as its own systemd unit. The panel runs inside the unit KDE made for
    the hotkey, and systemd kills everything in that unit when the panel closes, a plain child too."""
    r = subprocess.run(["systemd-run", "--user", "--quiet", "--collect", "--slice=app.slice",
                        "--unit=app-linuxtweaks-wallpaper-settings", "--property=Type=exec",
                        "--description=LinuxTweaks: settings", sys.executable, str(HERE / "wallpaper.py"),
                        "settings", page], capture_output=True, text=True)
    if r.returncode != 0:  # the unit name is taken: the window is open already (one at a time)
        subprocess.run(["notify-send", "-a", "LinuxTweaks", "-t", "3000", "-h", "boolean:transient:true",
                        "The settings window is already open"])

def window(which, page=""):
    """Runs panel.qml or settings.qml. The window prints one JSON command per line on stderr;
    we carry it out and rewrite the view file, which the window then reloads."""
    global QUIET
    QUIET = True
    import keymirror
    vfile = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / f"linuxtweaks-{which}.json"
    write_json(vfile, view(which))
    # QT_FORCE_STDERR_LOGGING: started from a hotkey (a systemd unit), Qt would send console.log to the
    # journal instead of our pipe, and the window's commands would never reach us.
    env = dict(os.environ, QML_XHR_ALLOW_FILE_READ="1", QT_QUICK_CONTROLS_STYLE="org.kde.desktop",
               QT_MESSAGE_PATTERN="%{message}", QT_FORCE_STDERR_LOGGING="1")
    p = subprocess.Popen([QML, str(HERE / f"{which}.qml"), "--", str(vfile), page],
                         stderr=subprocess.PIPE, text=True, env=env)
    live = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "linuxtweaks-keymirror-live.json"
    if which == "settings":
        keymirror.ui_live(live, write_json)  # what the Key mirror service does, live, while the window is open
    for line in p.stderr:
        if not line.startswith("LT "):
            continue
        msg = json.loads(line[3:])
        cmd = msg.pop("cmd")
        if cmd == "save":  # the settings window's Save: settings and/or image marks
            if "settings" in msg:
                save_settings(msg["settings"])
            if "marks" in msg:
                main("marks", data=msg["marks"])
            if "keymirror" in msg:
                keymirror.ui_save(msg["keymirror"])
        elif cmd == "km_test":  # press a virtual key in 3 s, so an app's keybind box can record it
            keymirror.ui_test(int(msg["key"]))
            continue
        elif cmd == "open":
            subprocess.Popen(["xdg-open", msg["path"]], start_new_session=True)
        elif cmd == "folder":
            subprocess.Popen(["dolphin", "--select", msg["path"]], start_new_session=True)
        elif cmd == "shortcuts":
            subprocess.Popen(["systemsettings", "kcm_keys"], start_new_session=True)
        elif cmd == "window":
            open_settings(msg.get("page", ""))
        else:
            main(cmd, msg.get("screen"), msg)
        write_json(vfile, view(which))
    p.wait()
    vfile.unlink(missing_ok=True)
    live.unlink(missing_ok=True)

if __name__ == "__main__":
    args = sys.argv[1:] + ["", ""]
    if args[0] in ("panel", "menu"):
        window("panel")  # outside the lock: the window can stay open as long as you like
    elif args[0] == "settings":
        window("settings", args[1])
    else:
        main(args[0], int(args[1]) if args[1].isdigit() else None)
