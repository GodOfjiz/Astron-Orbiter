"""Physical console (Teensy 4.1, firmware/astron_console) -> console server.

The firmware only reports raw switch and stick values over USB serial; the
meaning lives here:

  STAGE  any change (pushed in OR popped out) while ARM_R is on  -> GO
  ABORT  any change while ARM_L is on                            -> RESET
  GEARS  any change                                              -> LAND
  VIEW   any change                                              -> VIEW (outside <-> cockpit)

All panel buttons latch, so a change in either direction is one "press" and
the button position itself never matters (a button left pushed in by the last
visitor still works). Positions at power-up / reconnect are never a press.
ARM_L / ARM_R are normal toggles: their position DOES matter.

Sticks: raw 0..1023 -> -1..1 with the centre, dead zone, span and invert from
console_config.json (editable from the operator page). An axis does nothing
until it is enabled there, so unwired (floating) pins cannot move the camera.
"""
import json
import os
import threading
import time

try:
    import serial
    import serial.tools.list_ports
except ImportError:          # pyserial missing: the bridge stays disconnected
    serial = None

TEENSY_VID = 0x16C0
# firmware analog order: left stick X, Y, twist (pins 14 15 16), right stick
# X, Y, twist (pins 17 20 21), throttle slider (22)
AXES = ["L_X", "L_Y", "L_TW", "R_X", "R_Y", "R_TW", "THROTTLE"]
DEFAULT_AXIS = {"enabled": False, "invert": False, "center": 512, "deadzone": 40, "span": 400}
DEFAULT_CONFIG = {
    "axes": {name: dict(DEFAULT_AXIS) for name in AXES},
    # LEFT stick = camera: x = look right, y = look up, z = zoom out
    "camera": {"x": "L_X", "y": "L_TW", "z": "L_Y"},
    # RIGHT stick = fly the ship (turn rates): pitch up, yaw right, roll right
    "fly": {"pitch": "R_Y", "yaw": "R_TW", "roll": "R_X"},
    # THROTTLE slider (not centred): raw at the bottom / top end -> 0 .. 1
    "throttle": {"min": 30, "max": 1000},
}
RULES = [
    # (switch, required toggle(s) or None, action); a tuple = any one of them
    # STAGE accepts either ARMED toggle (20 Nov: the toggle a visitor used next to
    # STAGE is wired to pin 2 = ARM_L, so STAGE never armed)
    ("STAGE", ("ARM_R", "ARM_L"), "GO"),
    ("ABORT", ("ARM_L", "ARM_R"), "RESET"),   # either ARMED toggle (20 Nov)
    ("GEARS", None, "LAND"),
    ("VIEW", None, "VIEW"),
    ("TRN_BTN", None, "CAMHOME"),       # left (translation) stick push-button: camera back to start
]
# (A1 = ENGINE was dropped 20 Nov: A1 is not wired; the THROTTLE alone sets the engine power)


class TeensyBridge(threading.Thread):
    def __init__(self, config_path, on_command, on_stick):
        super().__init__(daemon=True)
        self.config_path = config_path
        self.on_command = on_command
        self.on_stick = on_stick
        self.lock = threading.Lock()
        self.config = self._load_config()
        self.connected = False
        self.port = None
        self.hello = None
        self.sw = {}               # name -> 0/1 (last known)
        self.synced = False        # got a full "S" line since connecting
        self.raw = [None] * len(AXES)
        self.stick = (0.0, 0.0, 0.0)     # camera from the left stick
        self.fly = (0.0, 0.0, 0.0, 0.0)  # pitch, yaw, roll (right stick), throttle 0..1
        self.events = []           # (time, text)
        self.lcd = None            # LCD1602 address reported by the firmware ("0x27", "none")
        self.lcd_want = ("ASTRON Sim", "Standing by")
        self.lcd_sent = None
        self.mode = None           # 'console' (astron_console) or 'pinfinder' (wiring debug)
        self.pins = {}             # pin finder: pin -> {"v", "analog", "t", "lo", "hi"}
        self.error = None if serial else "pyserial not installed"

    # ---------------- config ----------------
    def _load_config(self):
        cfg = json.loads(json.dumps(DEFAULT_CONFIG))
        try:
            with open(self.config_path, "r", encoding="utf-8") as f:
                saved = json.load(f)
            for name, a in saved.get("axes", {}).items():
                if name in cfg["axes"]:
                    cfg["axes"][name].update(a)
            cfg["camera"].update(saved.get("camera", {}))
            cfg["fly"].update(saved.get("fly", {}))
            cfg["throttle"].update(saved.get("throttle", {}))
        except (OSError, ValueError):
            pass
        return cfg

    def _save_config(self):
        tmp = self.config_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.config, f, indent=2)
        os.replace(tmp, self.config_path)

    def set_axis(self, name, q):
        with self.lock:
            a = self.config["axes"].get(name)
            if not a:
                return
            for key in ("enabled", "invert"):
                if key in q:
                    a[key] = q[key] in ("1", "true", "on")
            for key in ("deadzone", "span", "center"):
                if key in q:
                    try:
                        a[key] = max(1, min(1023, int(float(q[key]))))
                    except ValueError:
                        pass
            self._save_config()
            self._log(f"axis {name}: " + ", ".join(f"{k}={a[k]}" for k in ("enabled", "invert", "center", "deadzone", "span")))
        self._update_stick()

    def set_lcd(self, line1, line2):
        """Text for the ORBITAL PARAMETERS LCD (16 ASCII characters per line)."""
        def clean(s):
            return "".join(ch if 32 <= ord(ch) < 127 else "?" for ch in str(s))[:16]
        with self.lock:
            self.lcd_want = (clean(line1), clean(line2))

    def recenter(self):
        with self.lock:
            for i, name in enumerate(AXES):
                if self.raw[i] is not None:
                    self.config["axes"][name]["center"] = self.raw[i]
            self._save_config()
            self._log("sticks re-centred")
        self._update_stick()

    # ---------------- state for the operator page ----------------
    def snapshot(self):
        with self.lock:
            now = time.time()
            axes = []
            for i, name in enumerate(AXES):
                a = self.config["axes"][name]
                axes.append({"name": name, "raw": self.raw[i], "value": self._axis_value(i), **a})
            return {
                "connected": self.connected, "port": self.port, "hello": self.hello,
                "error": self.error, "switches": dict(self.sw), "axes": axes,
                "camera": self.config["camera"], "stick": self.stick,
                "fly_map": self.config["fly"], "fly": self.fly,
                "mode": self.mode,
                "lcd": self.lcd, "lcd_text": list(self.lcd_want),
                "pins": {str(p): {**d, "ago": now - d["t"] if d["t"] else None} for p, d in self.pins.items()},
                "events": [{"ago": now - t, "text": s} for t, s in self.events[-12:]][::-1],
            }

    def _log(self, text):
        self.events.append((time.time(), text))
        self.events = self.events[-40:]

    # ---------------- sticks ----------------
    def _axis_value(self, i):
        """Call with lock held. -1..1 (THROTTLE: 0..1), 0 when disabled / unknown."""
        a = self.config["axes"][AXES[i]]
        r = self.raw[i]
        if not a["enabled"] or r is None:
            return 0.0
        if AXES[i] == "THROTTLE":           # slider: bottom = 0, top = 1
            t = self.config["throttle"]
            v = (r - t["min"]) / max(1, t["max"] - t["min"])
            v = max(0.0, min(1.0, v))
            return 1.0 - v if a["invert"] else v
        d = r - a["center"]
        dz, span = a["deadzone"], max(a["span"], a["deadzone"] + 1)
        if abs(d) <= dz:
            return 0.0
        v = (abs(d) - dz) / (span - dz)
        v = min(1.0, v) * (1 if d > 0 else -1)
        return -v if a["invert"] else v

    def _update_stick(self):
        with self.lock:
            def val(axis_name):
                if axis_name in AXES:
                    return round(self._axis_value(AXES.index(axis_name)) * 20) / 20   # 0.05 steps
                return 0.0
            cam, fl = self.config["camera"], self.config["fly"]
            zero = (0.0, 0.0, 0.0)
            stick = (val(cam["x"]), val(cam["y"]), val(cam["z"])) if self.connected else zero
            fly = ((val(fl["pitch"]), val(fl["yaw"]), val(fl["roll"]), val("THROTTLE"))
                   if self.connected else (0.0, 0.0, 0.0, 0.0))
            changed = stick != self.stick or fly != self.fly
            self.stick, self.fly = stick, fly
        if changed:
            try:
                self.on_stick(stick, fly)
            except Exception as e:      # a file problem must not drop the USB link
                with self.lock:
                    self._log(f"stick update failed: {e}")

    # ---------------- switches ----------------
    def _switch_changed(self, name, value):
        """Call with lock held. Returns the action to send, or None."""
        old = self.sw.get(name)
        self.sw[name] = value
        if old is None or old == value:
            return None
        for sw_name, need, action in RULES:
            if name == sw_name:
                needs = need if isinstance(need, tuple) else ((need,) if need else ())
                if needs and not any(self.sw.get(n) for n in needs):
                    self._log(f"{name} {'in' if value else 'out'}: ignored, {' / '.join(needs)} off (not armed)")
                    return None
                self._log(f"{name} {'in' if value else 'out'} -> {action}")
                return action
        self._log(f"{name} {'on' if value else 'off'}")
        return None

    # ---------------- pin finder (wiring debug firmware) ----------------
    PF_ANALOG = {14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 38, 39, 40, 41}

    def _pin(self, p, v, changed):
        """Call with lock held."""
        d = self.pins.get(p)
        if d is None:
            d = self.pins[p] = {"v": v, "analog": p in self.PF_ANALOG, "t": None, "lo": v, "hi": v}
        if changed and d["v"] != v:
            d["t"] = time.time()
        d["v"] = v
        d["lo"], d["hi"] = min(d["lo"], v), max(d["hi"], v)

    def _handle_pinfinder(self, parts):
        """Call with lock held."""
        kind = parts[0]
        if kind == "START":                       # "START closed digital pins: 3 7"
            closed = {int(x) for x in parts[4:] if x.isdigit()}
            for p in range(42):
                if p not in self.PF_ANALOG:
                    self._pin(p, 1 if p in closed else 0, False)
        elif kind == "SNAP":
            for item in parts[1:]:
                if "=" in item:
                    p, v = item.split("=", 1)
                    if p.isdigit() and v.isdigit():
                        self._pin(int(p), int(v), False)
        elif kind in ("D", "A") and len(parts) == 3 and parts[1].isdigit() and parts[2].isdigit():
            p, v = int(parts[1]), int(parts[2])
            self._pin(p, v, True)
            if kind == "D":
                self._log(f"pin {p} {'closed (to GND)' if v else 'open'}")

    def _handle_line(self, line):
        actions = []
        with self.lock:
            parts = line.split()
            if not parts:
                return
            kind = parts[0]
            if kind == "PINFINDER":
                self.mode, self.hello = "pinfinder", line
                self.pins = {}
                self._log("Teensy runs the PIN FINDER (wiring debug): the panel does not control the simulator")
                return
            if self.mode == "pinfinder" and kind in ("START", "SNAP", "D", "A"):
                self._handle_pinfinder(parts)
                return
            if kind == "HELLO":
                self.mode = "console"
                self.hello = line
                self._log("console says: " + line)
            elif kind == "LCD" and len(parts) == 2:
                if parts[1] != self.lcd:
                    self._log("LCD display: " + ("found at " + parts[1] if parts[1] != "none" else "not found (check wiring / level shifter)"))
                self.lcd = parts[1]
                self.lcd_sent = None        # (re)send the current text
            elif kind == "S":
                values = {}
                for p in parts[1:]:
                    if "=" in p:
                        k, v = p.split("=", 1)
                        values[k] = 1 if v == "1" else 0
                if not self.synced:
                    self.sw.update(values)          # starting positions: never a press
                    self.synced = True
                else:
                    for k, v in values.items():     # catch anything a lost line missed
                        a = self._switch_changed(k, v)
                        if a:
                            actions.append(a)
            elif kind == "B" and len(parts) == 3 and self.synced:
                a = self._switch_changed(parts[1], 1 if parts[2] == "1" else 0)
                if a:
                    actions.append(a)
            elif kind == "A":
                for i, v in enumerate(parts[1:1 + len(AXES)]):
                    try:
                        self.raw[i] = int(v)
                    except ValueError:
                        pass
        for a in actions:
            try:
                self.on_command(a)
            except Exception as e:
                with self.lock:
                    self._log(f"command {a} failed: {e}")
        if kind == "A":
            self._update_stick()

    # ---------------- serial loop ----------------
    def _find_port(self):
        for p in serial.tools.list_ports.comports():
            if p.vid == TEENSY_VID:
                return p.device
        return None

    def run(self):
        if serial is None:
            return
        while True:
            port = self._find_port()
            if not port:
                time.sleep(2)
                continue
            try:
                with serial.Serial(port, 115200, timeout=0.5) as ser:
                    with self.lock:
                        self.connected, self.port, self.synced, self.error = True, port, False, None
                        self.mode, self.pins, self.hello = None, {}, None
                        self.lcd, self.lcd_sent = None, None
                        self._log(f"connected on {port}")
                    ser.write(b"?\n")
                    buf = b""
                    while True:
                        with self.lock:
                            want = self.lcd_want if self.mode == "console" and self.lcd not in (None, "none") else None
                            send = want is not None and want != self.lcd_sent
                            if send:
                                self.lcd_sent = want
                        if send:
                            ser.write(f"L1 {want[0]}\nL2 {want[1]}\n".encode("ascii"))
                        chunk = ser.read(256)
                        if chunk:
                            buf += chunk
                            while b"\n" in buf:
                                line, buf = buf.split(b"\n", 1)
                                self._handle_line(line.decode("ascii", "replace").strip())
            except Exception as e:          # unplugged, port busy (e.g. firmware upload) ...
                with self.lock:
                    self.connected = False
                    self.error = str(e)[:120]
                    self._log(f"disconnected: {self.error}")
                self._update_stick()        # sticks back to 0
                time.sleep(2)
