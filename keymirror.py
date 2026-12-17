#!/usr/bin/env python3
"""LinuxTweaks - Key mirror: a key you press also presses a virtual key (B -> F13), so an app can use the
virtual key as a global shortcut while B keeps typing a b everywhere.

Why: on KDE Wayland, apps like Discord get global keybinds through KDE's Global Shortcuts, and KDE swallows
a key once it's a shortcut. So Discord gets F13 (which nobody types) and B stays free.

Two halves live in this file:
- "run": the service. A root-owned copy (/usr/local/lib/linuxtweaks/keymirror.py) runs as the system user
  linuxtweaks-keymirror, which may read keyboards (group input) and create a virtual keyboard (/dev/uinput).
  It never grabs a keyboard: it only listens. It sleeps in select() until a key, a plugged-in keyboard or a
  settings change arrives. Settings come from ~/.config/linuxtweaks/keymirror/, which systemd shows it
  read-only (and nothing else of your home folder).
- "ui_*": the settings window side (the Key mirror tab), run as you by wallpaper.py's window bridge.
"""
import ctypes, errno, fcntl, glob, json, os, select, signal, socket, struct, subprocess, sys, threading, time
from pathlib import Path

SERVICE = "linuxtweaks-keymirror.service"
INSTALLED = "/usr/local/lib/linuxtweaks/keymirror.py"
CONF_SEEN_BY_SERVICE = "/usr/local/lib/linuxtweaks/config"   # systemd binds your settings folder here
SOCKET = "/run/linuxtweaks-keymirror/events.sock"            # live events for the settings window
CONF_NAME = "keymirror.json"
DEFAULTS = {"enabled": True,
            "maps": [{"from": 48, "to": 183}, {"from": 8, "to": 184}],  # B -> F13, 7 -> F14
            "mod_variants": True}  # also fire while Shift/Ctrl/Alt is held (set on the apps' KDE shortcuts)
VKEYS = list(range(183, 195))      # F13..F24, the keys the virtual keyboard can press

# ---------- Linux input (linux/input.h, linux/uinput.h) ----------

EV_SYN, EV_KEY, SYN_REPORT, SYN_DROPPED = 0, 1, 0, 3
EVENT = struct.Struct("llHHi")     # struct input_event on 64-bit: time (2 longs), type, code, value
KEY_MAX_BYTES = 96                 # (KEY_MAX 0x2ff + 1) / 8
def _ioc(d, t, nr, size): return (d << 30) | (size << 16) | (ord(t) << 8) | nr
EVIOCGBIT_KEY = _ioc(2, "E", 0x20 + EV_KEY, KEY_MAX_BYTES)
EVIOCGNAME = _ioc(2, "E", 0x06, 256)
EVIOCGKEY = _ioc(2, "E", 0x18, KEY_MAX_BYTES)  # which keys are down right now
UI_SET_EVBIT, UI_SET_KEYBIT = _ioc(1, "U", 100, 4), _ioc(1, "U", 101, 4)
UI_DEV_SETUP = _ioc(1, "U", 3, 92)  # struct uinput_setup: input_id (4 x u16), name[80], ff_effects_max
UI_DEV_CREATE, UI_DEV_DESTROY = _ioc(0, "U", 1, 0), _ioc(0, "U", 2, 0)
BUS_VIRTUAL = 0x06

def key_names():
    """evdev key code -> name on a US layout (the physical key, like Linux sees it)."""
    n = {1: "Esc", 14: "Backspace", 15: "Tab", 28: "Enter", 29: "Left Ctrl", 42: "Left Shift", 43: "\\",
         54: "Right Shift", 56: "Left Alt", 57: "Space", 58: "Caps Lock", 69: "Num Lock", 70: "Scroll Lock",
         55: "Num *", 74: "Num -", 78: "Num +", 83: "Num .", 86: "< > (ISO)", 96: "Num Enter", 97: "Right Ctrl",
         98: "Num /", 99: "Print", 100: "Right Alt", 102: "Home", 103: "Up", 104: "Page Up", 105: "Left",
         106: "Right", 107: "End", 108: "Down", 109: "Page Down", 110: "Insert", 111: "Delete", 113: "Mute",
         114: "Volume Down", 115: "Volume Up", 119: "Pause", 125: "Left Meta", 126: "Right Meta", 127: "Menu",
         163: "Next track", 164: "Play/Pause", 165: "Previous track", 166: "Stop"}
    for start, keys in ((2, "1234567890-="), (16, "QWERTYUIOP[]"), (30, "ASDFGHJKL;'`"), (44, "ZXCVBNM,./")):
        n.update({start + i: c for i, c in enumerate(keys)})
    n.update({59 + i: f"F{i + 1}" for i in range(10)})
    n.update({87: "F11", 88: "F12"})
    n.update({183 + i: f"F{13 + i}" for i in range(12)})
    n.update({code: f"Num {d}" for code, d in zip((71, 72, 73, 75, 76, 77, 79, 80, 81, 82), "7894561230")})
    return n

NAMES = key_names()
def name(code): return NAMES.get(code, f"Key {code}")

class VirtualKeyboard:
    """A keyboard made of thin air (uinput) that can press F13..F24."""
    def __init__(self, label):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK | os.O_CLOEXEC)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_KEY)
        for k in VKEYS:
            fcntl.ioctl(self.fd, UI_SET_KEYBIT, k)
        fcntl.ioctl(self.fd, UI_DEV_SETUP, struct.pack("HHHH80sI", BUS_VIRTUAL, 0, 0, 1, label.encode(), 0))
        fcntl.ioctl(self.fd, UI_DEV_CREATE)

    def key(self, code, down):
        os.write(self.fd, EVENT.pack(0, 0, EV_KEY, code, 1 if down else 0) + EVENT.pack(0, 0, EV_SYN, SYN_REPORT, 0))

    def close(self):  # the kernel lets go of any key still down when the device goes away
        try:
            fcntl.ioctl(self.fd, UI_DEV_DESTROY)
        finally:
            os.close(self.fd)

def load_config(folder):
    try:
        c = json.loads((Path(folder) / CONF_NAME).read_text())
        return {**DEFAULTS, **c}
    except (OSError, ValueError):
        return None


# ---------- the service ----------

class Inotify:
    """Tells us when a keyboard appears (/dev/input) or the settings change, without polling."""
    CREATE, ATTRIB, CLOSE_WRITE, MOVED_TO, DELETE = 0x100, 0x004, 0x008, 0x080, 0x200
    def __init__(self):
        self.libc = ctypes.CDLL(None, use_errno=True)
        self.fd = self.libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        self.wd = {}
    def watch(self, path, mask):
        wd = self.libc.inotify_add_watch(self.fd, path.encode(), mask)
        if wd >= 0:
            self.wd[wd] = path
        return wd >= 0
    def read(self):
        """[(folder, file name)]"""
        out, buf = [], os.read(self.fd, 4096)
        i = 0
        while i < len(buf):
            wd, mask, cookie, size = struct.unpack_from("iIII", buf, i)
            out.append((self.wd.get(wd), buf[i + 16:i + 16 + size].rstrip(b"\0").decode()))
            i += 16 + size
        return out

def log(*a): print(*a, flush=True)  # goes to the journal; never logs which keys you press

class Mirror:
    def __init__(self):
        self.cfg = {"enabled": False, "maps": []}
        self.maps = {}        # real key -> virtual key
        self.devs = {}        # fd -> (path, name)
        self.held = {}        # (fd, real key) -> virtual key, for keys down right now
        self.count = {}       # virtual key -> how many real keys hold it down
        self.out = None       # the virtual keyboard
        self.clients = []
        self.ino = Inotify()
        self.ino.watch("/dev/input", Inotify.CREATE | Inotify.ATTRIB)
        if not self.ino.watch(CONF_SEEN_BY_SERVICE, Inotify.CLOSE_WRITE | Inotify.MOVED_TO | Inotify.DELETE):
            log("No settings folder; nothing to do until the service is reinstalled")
        try:
            os.unlink(SOCKET)
        except OSError:
            pass
        self.srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_NONBLOCK | socket.SOCK_CLOEXEC)
        self.srv.bind(SOCKET)
        os.chmod(SOCKET, 0o666)  # the settings window (you) may listen; it only ever hears mapped keys
        self.srv.listen(4)

    # --- settings ---
    def reload(self):
        cfg = load_config(CONF_SEEN_BY_SERVICE) or {"enabled": False, "maps": []}
        maps = {int(m["from"]): int(m["to"]) for m in cfg["maps"] if int(m["to"]) in VKEYS and int(m["from"]) not in VKEYS}
        on = bool(cfg["enabled"]) and bool(maps)
        self.release_all()
        self.maps = maps if on else {}
        if on:
            if not self.out:
                self.out = VirtualKeyboard("LinuxTweaks key mirror")
            self.scan()
        else:  # off: read no keyboard at all
            for fd in list(self.devs):
                self.drop(fd)
            if self.out:
                self.out.close()
                self.out = None
        log("On:" if on else "Off.", ", ".join(f"{name(a)} -> {name(b)}" for a, b in maps.items()) if on else "")
        self.status()

    # --- keyboards ---
    def scan(self):
        for path in sorted(glob.glob("/dev/input/event*")):
            self.try_open(path)

    def try_open(self, path):
        if not self.maps or any(p == path for p, _ in self.devs.values()):
            return
        sysdev = os.path.realpath(f"/sys/class/input/{os.path.basename(path)}/device")
        if "/devices/virtual/" in sysdev:  # our own virtual keyboard, Steam's, etc.: never mirror those
            return
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
        except OSError:
            return  # not ours to read yet (udev sets the group a moment later: we retry on ATTRIB)
        try:
            bits = bytearray(KEY_MAX_BYTES)
            fcntl.ioctl(fd, EVIOCGBIT_KEY, bits)
            nm = bytearray(256)
            fcntl.ioctl(fd, EVIOCGNAME, nm)
        except OSError:
            bits, nm = bytearray(KEY_MAX_BYTES), bytearray(256)
        has = lambda k: bits[k // 8] >> (k % 8) & 1
        if not all(has(k) for k in (30, 44, 57, 28)):  # A, Z, Space, Enter: a real keyboard
            os.close(fd)
            return
        self.devs[fd] = (path, nm.split(b"\0")[0].decode(errors="replace"))
        log("Listening to", self.devs[fd][1], path)
        self.status()

    def drop(self, fd):
        for (f, real) in [h for h in self.held if h[0] == fd]:
            self.press(self.held.pop((f, real)), False, real)
        path, nm = self.devs.pop(fd)
        os.close(fd)
        log("Stopped listening to", nm, path)
        self.status()

    def read_keys(self, fd):
        try:
            buf = os.read(fd, EVENT.size * 64)
        except OSError as e:
            if e.errno != errno.EAGAIN:
                self.drop(fd)  # unplugged
            return
        for i in range(0, len(buf) - EVENT.size + 1, EVENT.size):
            _, _, typ, code, value = EVENT.unpack_from(buf, i)
            if typ == EV_SYN and code == SYN_DROPPED:  # the kernel lost events: maybe a release, so check
                self.resync(fd)
                continue
            if typ != EV_KEY or value == 2 or code not in self.maps:  # 2 = auto-repeat: ignore
                continue
            if value == 1 and (fd, code) not in self.held:
                self.held[(fd, code)] = self.maps[code]
                self.press(self.maps[code], True, code)
            elif value == 0 and (fd, code) in self.held:
                self.press(self.held.pop((fd, code)), False, code)

    def resync(self, fd):
        """After lost events: let go of every mirrored key that isn't really down anymore (no stuck mute)."""
        down = bytearray(KEY_MAX_BYTES)
        try:
            fcntl.ioctl(fd, EVIOCGKEY, down)
        except OSError:
            pass
        for (f, real) in [h for h in self.held if h[0] == fd]:
            if not down[real // 8] >> (real % 8) & 1:
                self.press(self.held.pop((f, real)), False, real)

    # --- the virtual key ---
    def press(self, vkey, down, real):
        n = self.count.get(vkey, 0) + (1 if down else -1)
        self.count[vkey] = max(0, n)
        if self.out and ((down and n == 1) or (not down and n == 0)):
            self.out.key(vkey, down)
            self.tell({"from": real, "to": vkey, "down": down})

    def release_all(self):
        for (fd, real), vkey in list(self.held.items()):
            self.press(vkey, False, real)
        self.held.clear()
        self.count.clear()

    # --- the settings window's live view ---
    def status(self):
        self.tell({"on": bool(self.maps), "keyboards": sorted({nm for _, nm in self.devs.values()})})

    def tell(self, msg):
        data = (json.dumps(msg) + "\n").encode()
        for c in list(self.clients):
            try:
                c.send(data)
            except OSError:
                self.clients.remove(c)
                c.close()

    def run(self):
        self.reload()
        while True:
            r, _, _ = select.select([self.ino.fd, self.srv, *self.clients, *self.devs], [], [])
            for fd in r:
                if fd == self.ino.fd:
                    changed = self.ino.read()
                    if any(folder == CONF_SEEN_BY_SERVICE and f == CONF_NAME for folder, f in changed):
                        self.reload()
                    for folder, f in changed:
                        if folder == "/dev/input" and f.startswith("event"):
                            self.try_open(f"/dev/input/{f}")
                elif fd is self.srv:
                    try:
                        c, _ = self.srv.accept()
                    except OSError:
                        continue
                    c.setblocking(False)
                    if len(self.clients) >= 4:
                        c.close()
                        continue
                    self.clients.append(c)
                    self.status()
                elif fd in self.clients:  # a window closed (or said something: we don't listen)
                    try:
                        gone = not fd.recv(64)
                    except OSError:
                        gone = True
                    if gone:
                        self.clients.remove(fd)
                        fd.close()
                elif fd in self.devs:
                    self.read_keys(fd)


# ---------- the settings window side (runs as you) ----------

HOME = Path.home()
CONF_DIR = HOME / ".config/linuxtweaks/keymirror"
FKEYS_OPTION = "fkeys:basic_13-24"
QT_SHIFT, QT_CTRL, QT_ALT, QT_META = 0x02000000, 0x04000000, 0x08000000, 0x10000000
QT_MODS = QT_SHIFT | QT_CTRL | QT_ALT | QT_META
VARIANTS = (0, QT_SHIFT, QT_CTRL, QT_ALT, QT_CTRL | QT_SHIFT)  # what "also while Shift/Ctrl/Alt" adds
def qt_fkey(vkey): return 0x0100003C + vkey - 183  # Qt::Key_F13 is 0x0100003C

def qt_name(code):
    mods = [n for bit, n in ((QT_CTRL, "Ctrl"), (QT_ALT, "Alt"), (QT_SHIFT, "Shift"), (QT_META, "Meta")) if code & bit]
    k = code & ~QT_MODS
    if 0x01000030 <= k <= 0x01000052:
        key = f"F{k - 0x01000030 + 1}"
    elif 0x20 < k < 0x7F:
        key = chr(k)
    else:
        key = {0x20: "Space", 0x01000012: "Left", 0x01000013: "Up", 0x01000014: "Right", 0x01000015: "Down",
               0x01000000: "Esc", 0x01000001: "Tab", 0x01000004: "Enter"}.get(k, hex(k))
    return "+".join(mods + [key])

def write_config(cfg):
    CONF_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(CONF_DIR, 0o755)  # the service reads it as its own user
    tmp = CONF_DIR / (CONF_NAME + ".tmp")
    tmp.write_text(json.dumps(cfg, indent=1))
    os.chmod(tmp, 0o644)
    tmp.replace(CONF_DIR / CONF_NAME)  # the service sees one MOVED_TO and reloads

def busctl(*args):
    r = subprocess.run(["busctl", "--user", "--json=short", *args], capture_output=True, text=True)
    try:
        return json.loads(r.stdout)["data"] if r.returncode == 0 else None
    except ValueError:
        return None

def all_shortcuts():
    """[(component, action, component name, action name, [Qt key codes])] for every KDE global shortcut."""
    out = []
    for path in (busctl("call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel", "allComponents") or [[]])[0]:
        for i in (busctl("call", "org.kde.kglobalaccel", path, "org.kde.kglobalaccel.Component", "allShortcutInfos") or [[]])[0]:
            out.append((i[2], i[0], i[3], i[1], i[6]))
    return out

def set_shortcut(comp, action, comp_name, action_name, codes):
    args = ["call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel", "setForeignShortcutKeys",
            "asa(ai)", "4", comp, action, comp_name, action_name, str(len(codes))]
    for c in codes:
        args += ["4", str(c), "0", "0", "0"]
    busctl(*args)

def is_plain(code):
    """A shortcut on a key you type (a letter, digit, space...), with no Ctrl/Alt/Meta: KDE swallows that key."""
    return not code & (QT_CTRL | QT_ALT | QT_META) and 0x20 <= (code & ~QT_MODS) < 0x7F

def kxkb(key, value=None):
    if value is None:
        r = subprocess.run(["kreadconfig6", "--file", "kxkbrc", "--group", "Layout", "--key", key], capture_output=True, text=True)
        return r.stdout.strip()
    # --notify: KWin (6.5+) watches kxkbrc for this and applies it at once (KDE bug 485362)
    subprocess.run(["kwriteconfig6", "--notify", "--file", "kxkbrc", "--group", "Layout", "--key", key, value])

def fkeys_on():
    return FKEYS_OPTION in kxkb("Options").split(",")

def fkeys_live():
    """Does KDE really send F13 as F13 right now? Asks for the keymap KWin gives apps (needs no focus)."""
    r = subprocess.run(["xkbcli", "dump-keymap-wayland"], capture_output=True, text=True, timeout=5)
    for line in r.stdout.splitlines():
        if line.strip().startswith("key <FK13>"):
            return "F13" in line.replace("<FK13>", "")
    return None  # couldn't tell

def set_fkeys(on):
    """KDE's keyboard option "Use F13-F24 as usual function keys". Without it, X/Wayland's default keymap
    turns F13 into Tools, F14-F18 into Launch5-9, F20 into Microphone Mute, F21-F23 into touchpad keys."""
    opts = [o for o in kxkb("Options").split(",") if o and o != FKEYS_OPTION] + ([FKEYS_OPTION] if on else [])
    if not kxkb("LayoutList"):  # KDE follows the system layout until kxkbrc names one: keep that same layout
        def prop(p):
            r = subprocess.run(["busctl", "--json=short", "get-property", "org.freedesktop.locale1",
                                "/org/freedesktop/locale1", "org.freedesktop.locale1", p], capture_output=True, text=True)
            try:
                return json.loads(r.stdout)["data"]
            except ValueError:
                return ""
        kxkb("LayoutList", prop("X11Layout") or "us")
        kxkb("VariantList", prop("X11Variant"))
        if prop("X11Model"):
            kxkb("Model", prop("X11Model"))
        kxkb("Use", "true")
    kxkb("ResetOldOptions", "true")
    kxkb("Options", ",".join(opts))  # last, so KWin applies the full set in one go

def service_state():
    """(text, ok) for the status line."""
    if not Path(f"/etc/systemd/system/{SERVICE}").exists():
        return "Not installed. Run once in a terminal: sudo ~/Projects/LinuxTweaks/keymirror-install.sh", False
    active = subprocess.run(["systemctl", "is-active", SERVICE], capture_output=True, text=True).stdout.strip()
    try:
        same = Path(INSTALLED).read_bytes() == Path(__file__).read_bytes()
    except OSError:
        same = False
    if active != "active":
        return f"Service is {active or 'not running'}. See: journalctl -u {SERVICE}", False
    if not same:
        return "Running, but an older copy: run sudo ~/Projects/LinuxTweaks/keymirror-install.sh again", False
    return "Running", True

def ui_view(live_file):
    cfg = load_config(CONF_DIR) or dict(DEFAULTS)
    vk_codes = {qt_fkey(v) for v in VKEYS}
    bound, plain = [], []
    for comp, action, comp_name, action_name, codes in all_shortcuts():
        if any(c & ~QT_MODS in vk_codes for c in codes):
            bound.append({"app": comp_name, "action": action_name, "keys": ", ".join(qt_name(c) for c in codes)})
        for c in codes:
            if is_plain(c):
                plain.append({"app": comp_name, "action": action_name, "key": qt_name(c)})
    text, ok = service_state()
    return {"config": cfg, "names": [[c, n] for c, n in sorted(NAMES.items()) if c not in VKEYS],
            "vkeys": [[v, name(v)] for v in VKEYS], "status": text, "ok": ok, "fkeys": fkeys_on(), "fkeys_live": fkeys_live(),
            "bound": bound, "plain": plain, "live_file": str(live_file)}

def ui_save(data):
    cfg = {**DEFAULTS, **{k: data[k] for k in DEFAULTS if k in data}}
    maps = {}  # one row per real key (the service can only mirror a key one way); the first one wins
    for m in cfg["maps"]:
        if int(m["to"]) in VKEYS and int(m["from"]) not in VKEYS:
            maps.setdefault(int(m["from"]), int(m["to"]))
    cfg["maps"] = [{"from": a, "to": b} for a, b in maps.items()]
    write_config(cfg)
    if "fkeys" in data and bool(data["fkeys"]) != fkeys_on():
        set_fkeys(bool(data["fkeys"]))
    # The apps' KDE shortcuts on our virtual keys: add (or take away) the Shift/Ctrl/Alt copies.
    vks = {qt_fkey(m["to"]) for m in cfg["maps"]}
    for comp, action, comp_name, action_name, codes in all_shortcuts():
        ours = {c for c in codes if not c & QT_MODS} & vks  # only shortcuts on the plain key (an app's own Ctrl+F14 stays)
        if not ours:
            continue
        keep = [c for c in codes if c & ~QT_MODS not in ours or c & QT_MODS not in VARIANTS]
        add = [k | m for k in sorted(ours) for m in (VARIANTS if cfg["mod_variants"] else (0,))]
        new = keep + [c for c in add if c not in keep]
        if sorted(new) != sorted(codes):
            set_shortcut(comp, action, comp_name, action_name, new)

def ui_test(vkey, delay=3.0, hold=0.3):
    """Presses a virtual key in a few seconds, as you (your login may use /dev/uinput), so you can click an
    app's keybind box first. Runs in a thread; the window stays usable."""
    def go():
        time.sleep(max(0.0, delay - 0.5))
        try:
            kb = VirtualKeyboard("LinuxTweaks key mirror test")
        except OSError as e:
            subprocess.run(["notify-send", "-a", "LinuxTweaks", f"Test press failed: {e}"])
            return
        time.sleep(0.5)  # give KDE a moment to see the new keyboard
        kb.key(vkey, True)
        time.sleep(hold)
        kb.key(vkey, False)
        time.sleep(0.1)
        kb.close()
    threading.Thread(target=go, daemon=True).start()

def ui_live(live_file, write_json):
    """While the settings window is open: listens to the service and keeps the last few events in a small
    file the Key mirror tab reads."""
    def go():
        state = {"rev": 0, "events": [], "keyboards": [], "on": False, "connected": False}
        while True:
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(SOCKET)
                state["connected"] = True
                for line in s.makefile():
                    m = json.loads(line)
                    if "keyboards" in m:
                        state.update(keyboards=m["keyboards"], on=m["on"])
                    else:
                        ev = f"{time.strftime('%H:%M:%S')}  {name(m['from'])} → {name(m['to'])} {'down' if m['down'] else 'up'}"
                        state["events"] = (state["events"] + [ev])[-6:]
                    state["rev"] += 1
                    write_json(live_file, state)
            except OSError:
                pass
            state["connected"] = False
            state["rev"] += 1
            write_json(live_file, state)
            time.sleep(2)  # service not running: try again now and then
    threading.Thread(target=go, daemon=True).start()


if __name__ == "__main__":
    cmd = (sys.argv[1:] + [""])[0]
    if cmd == "run":
        signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
        Mirror().run()
    elif cmd == "init":  # install.sh: write the default settings if there are none yet
        if not load_config(CONF_DIR):
            write_config(dict(DEFAULTS))
        else:
            os.chmod(CONF_DIR, 0o755)
            os.chmod(CONF_DIR / CONF_NAME, 0o644)
    else:
        sys.exit("usage: keymirror.py run | init")
