"""Astron Sim console server.

Connects the touch panel (USB-C screen) and the operator page (laptop) with
the Orbiter script AstronDemo.lua through small files, so no keyboard focus
is needed:

    Orbiter-2024/Astron_io/cmd.txt      "<seq> GO|LAND|RESET" lines  (we write)
    Orbiter-2024/Astron_io/cam.txt      "x y z" camera rates -1..1    (we write)
    Orbiter-2024/Astron_io/status.json  mission + debug values        (script writes)

Run (Thonny's Python has everything needed):
    "%LOCALAPPDATA%\\Programs\\Thonny\\python.exe" console\\astron_server.py
Then open
    http://127.0.0.1:8060/panel      touch panel  (USB-C screen)
    http://127.0.0.1:8060/operator   operator page (laptop)

Options: --orbiter <Orbiter folder>   --port <port>
"""
import argparse
import json
import os
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

HERE = os.path.dirname(os.path.abspath(__file__))
WEB = os.path.join(HERE, "web")
PAGES = {"/": "display.html", "/display": "display.html", "/panel": "panel.html", "/operator": "operator.html"}
BRAND = os.path.join(HERE, "brand")
IMAGE_TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".svg": "image/svg+xml"}
ACTIONS = {"GO", "LAND", "RESET", "VIEW", "CAMHOME", "ENGINE"}
CAM_TIMEOUT = 0.6      # s: camera stops if a page stops sending (e.g. closed mid-touch)
KEEP_CMDS = 20         # lines kept in cmd.txt

ZERO = (0.0, 0.0, 0.0)

lock = threading.Lock()
state = {
    "seq": int(time.time() * 1000),   # always larger than any earlier run
    "cmds": [],                        # recent (seq, action, source, time)
    "cam": ZERO,                       # what the script gets (touch wins over the sticks)
    "cam_touch": ZERO,                 # from the touch panel
    "cam_time": 0.0,                   # last touch-panel update
    "cam_stick": ZERO,                 # from the physical console (left stick)
    "fly": (0.0, 0.0, 0.0, 0.0),       # right stick: pitch, yaw, roll + throttle 0..1
    "fly_console": (0.0, 0.0, 0.0, 0.0),   # last values from the physical console
    "throttle_test": None,             # operator page test slider (None = use the console)
    "status": None,                    # last good status.json content
    "status_time": 0.0,                # when status.json last changed
    "status_mtime": 0.0,
}
bridge = None                          # TeensyBridge, set in main()


def atomic_write(path, text):
    """Write via a temp file. Windows refuses to replace a file while the
    simulator script has it open for reading (seen 20 Nov: 'Access is denied'),
    so retry briefly. Returns False if it still failed; the watchdog retries."""
    tmp = path + ".tmp"
    for _ in range(20):
        try:
            with open(tmp, "w", encoding="ascii") as f:
                f.write(text)
            os.replace(tmp, path)
            return True
        except OSError:
            time.sleep(0.005)
    return False


# What each file on disk says. The watchdog rewrites any file that does not
# match the wanted state, so a failed write can never leave a stale command.
written = {"cmds": None, "cam": None, "fly": None}


def write_cmds(io_dir):
    lines = "".join(f"{s} {a}\n" for s, a, _, _ in state["cmds"][-KEEP_CMDS:])
    if atomic_write(os.path.join(io_dir, "cmd.txt"), lines):
        written["cmds"] = lines


def write_cam(io_dir, cam):
    if atomic_write(os.path.join(io_dir, "cam.txt"), "%.3f %.3f %.3f\n" % cam):
        written["cam"] = cam


def write_fly(io_dir, fly):
    # right stick: pitch up, yaw right, roll right (-1..1) -> turn rates; throttle 0..1 -> main engine
    if atomic_write(os.path.join(io_dir, "fly.txt"), "%.3f %.3f %.3f %.3f\n" % fly):
        written["fly"] = fly


def update_fly(io_dir):
    """Call with lock held: console values, throttle replaced by the operator's test slider if set."""
    p, y, r, t = state["fly_console"]
    if state["throttle_test"] is not None:
        t = state["throttle_test"]
    fly = (p, y, r, t)
    state["fly"] = fly
    if written["fly"] != fly:
        write_fly(io_dir, fly)          # if it fails, the watchdog retries within 0.1 s


def resync_files(io_dir):
    """Call with lock held: rewrite any file that is not what it should be."""
    lines = "".join(f"{s} {a}\n" for s, a, _, _ in state["cmds"][-KEEP_CMDS:])
    if written["cmds"] != lines:
        write_cmds(io_dir)
    if written["cam"] != state["cam"]:
        write_cam(io_dir, state["cam"])
    if written["fly"] != state["fly"]:
        write_fly(io_dir, state["fly"])


def read_status(io_dir):
    path = os.path.join(io_dir, "status.json")
    try:
        mtime = os.path.getmtime(path)
        if mtime == state["status_mtime"]:
            return
        with open(path, "r", encoding="ascii") as f:
            data = json.load(f)
        state["status"] = data
        state["status_mtime"] = mtime
        state["status_time"] = time.time()
    except (OSError, ValueError):
        pass   # missing or half-written: keep the last good one


def update_cam(io_dir):
    """Call with lock held. Touch panel wins while it is being used, else the sticks."""
    touch_live = state["cam_touch"] != ZERO and time.time() - state["cam_time"] <= CAM_TIMEOUT
    cam = state["cam_touch"] if touch_live else state["cam_stick"]
    if cam != state["cam"]:
        state["cam"] = cam
        write_cam(io_dir, cam)


def issue_command(io_dir, action, src):
    """Call with lock held. Returns the sequence number."""
    state["seq"] += 1
    state["cmds"].append((state["seq"], action, src, time.time()))
    state["cmds"] = state["cmds"][-KEEP_CMDS:]
    write_cmds(io_dir)
    print(time.strftime("%H:%M:%S"), "command", action, "from", src)
    return state["seq"]


def lcd_text():
    """Call with lock held. Two 16-character lines for the ORBITAL PARAMETERS LCD."""
    st = state["status"]
    live = st and state["status_time"] and time.time() - state["status_time"] < 3
    if not live:
        return "ASTRON Sim", "Standing by"
    m = int(round(st.get("mission", 0)))
    alt = st.get("alt_km", 0)
    kmh = st.get("speed", 0) * 3.6
    if m == 1:
        if st.get("engine_on"):
            top = f"M1 ENGINE {st.get('throttle', 0) * 100:3.0f}%"
        elif st.get("engine_lock") and st.get("throttle", 0) >= 0.05:
            top = "THROTTLE TO 0"          # slider left up by the last visitor
        else:
            top = f"MISSION {m}  ORBIT"
        return top, f"ALT{alt:4.0f}km V{kmh / 1000:4.1f}k"   # 16 chars
    ms = int(round(st.get("mstate", 0)))          # 1 burn 2 travel 3 orbit 4 align 5 descent 6 landed
    if ms == 1:
        return "M2 LUNAR BURN", "LEAVING EARTH"
    if ms == 2:
        return "M2 TO THE MOON", f"DIST {max(0, st.get('moon_alt_m', 0)) / 1000:8.0f}km"
    if ms == 3:
        return "M2 LUNAR ORBIT", f"ALT {st.get('moon_alt_m', 0) / 1000:5.1f} km"
    if ms == 4:
        return "M3 LANDING", "GEAR DOWN"
    if ms == 5:
        return "M3 DESCENT", f"H{st.get('land_h', 0):5.0f}m V{st.get('land_vz', 0):4.0f}"
    if ms == 6:
        return "M3 TOUCHDOWN!", "APOLLO 11 SITE"
    return f"MISSION {m}", f"MOON {st.get('moon_km', 0):7.0f}km"


def watchdog(io_dir):
    """Stops the touch camera when no page refreshes it; polls status.json;
    feeds the console LCD."""
    t_lcd = 0.0
    while True:
        time.sleep(0.1)
        if bridge and time.time() - t_lcd > 0.5:
            t_lcd = time.time()
            with lock:
                l1, l2 = lcd_text()
            bridge.set_lcd(l1, l2)
        with lock:
            if state["cam_touch"] != ZERO and time.time() - state["cam_time"] > CAM_TIMEOUT:
                state["cam_touch"] = ZERO
            update_cam(io_dir)
            resync_files(io_dir)
            read_status(io_dir)


def make_handler(io_dir):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):   # keep the console quiet
            pass

        def send_json(self, obj, code=200):
            body = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            url = urlparse(self.path)
            q = {k: v[0] for k, v in parse_qs(url.query).items()}
            if url.path in PAGES:
                return self.send_file(PAGES[url.path])
            if url.path == "/api/cmd":
                return self.api_cmd(q)
            if url.path == "/api/cam":
                return self.api_cam(q)
            if url.path == "/api/status":
                return self.api_status()
            if url.path == "/api/console":
                return self.api_console(q)
            if url.path == "/api/throttle":
                # operator test slider: /api/throttle?t=0.5   or  ?t=off (use the console slider)
                with lock:
                    try:
                        state["throttle_test"] = max(0.0, min(1.0, float(q.get("t"))))
                    except (TypeError, ValueError):
                        state["throttle_test"] = None
                    update_fly(io_dir)
                    return self.send_json({"ok": True, "throttle_test": state["throttle_test"]})
            if url.path.startswith("/brand/"):
                return self.send_brand(url.path[len("/brand/"):])
            self.send_error(404)

        def send_brand(self, name):
            # logos from console/brand (plain file names only)
            ext = os.path.splitext(name)[1].lower()
            if "/" in name or "\\" in name or ".." in name or ext not in IMAGE_TYPES:
                return self.send_error(404)
            try:
                with open(os.path.join(BRAND, name), "rb") as f:
                    body = f.read()
            except OSError:
                return self.send_error(404)
            self.send_response(200)
            self.send_header("Content-Type", IMAGE_TYPES[ext])
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        do_POST = do_GET

        def send_file(self, name):
            path = os.path.join(WEB, name)
            try:
                with open(path, "rb") as f:
                    body = f.read()
            except OSError:
                return self.send_error(404)
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def api_cmd(self, q):
            action = q.get("a", "").upper()
            if action not in ACTIONS:
                return self.send_json({"ok": False, "error": "unknown action"}, 400)
            with lock:
                seq = issue_command(io_dir, action, q.get("src", "?"))
            self.send_json({"ok": True, "seq": seq})

        def api_cam(self, q):
            def num(k):
                try:
                    return max(-1.0, min(1.0, float(q.get(k, 0))))
                except ValueError:
                    return 0.0
            cam = (num("x"), num("y"), num("z"))
            with lock:
                state["cam_time"] = time.time()
                state["cam_touch"] = cam
                update_cam(io_dir)
            self.send_json({"ok": True})

        def api_status(self):
            with lock:
                age = time.time() - state["status_time"] if state["status_time"] else None
                self.send_json({
                    "status": state["status"],
                    "status_age": age,          # s since the script last wrote it
                    "cam": state["cam"],
                    "cmds": [{"seq": s, "action": a, "src": src, "ago": time.time() - t}
                             for s, a, src, t in state["cmds"][-8:]],
                    "console": bridge.snapshot() if bridge else None,
                    "fly": state["fly"], "throttle_test": state["throttle_test"],
                })

        def api_console(self, q):
            """Calibration from the operator page:
               /api/console?axis=ROT_X&enabled=1|0&invert=1|0&deadzone=40&span=400
               /api/console?recenter=1      (hands off the sticks first)"""
            if not bridge:
                return self.send_json({"ok": False, "error": "no bridge"}, 500)
            if q.get("recenter"):
                bridge.recenter()
            elif q.get("axis"):
                bridge.set_axis(q["axis"], q)
            self.send_json({"ok": True, "console": bridge.snapshot()})

    return Handler


class ExclusiveServer(ThreadingHTTPServer):
    """On Windows SO_REUSEADDR lets a SECOND server bind the same port (seen
    20 Nov: three copies running). Refuse instead, so only one ever runs."""
    allow_reuse_address = False

    def server_bind(self):
        import socket
        if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--orbiter", default=os.path.join(os.path.expanduser("~"), "Downloads", "Orbiter-2024"))
    ap.add_argument("--port", type=int, default=8060)
    args = ap.parse_args()

    io_dir = os.path.join(args.orbiter, "Astron_io")
    os.makedirs(io_dir, exist_ok=True)

    # bind first: a second copy must stop before it touches any file
    try:
        srv = ExclusiveServer(("127.0.0.1", args.port), make_handler(io_dir))
    except OSError:
        print(f"Port {args.port} is already in use: the console server is already running.")
        time.sleep(5)
        return

    with lock:
        write_cmds(io_dir)                       # empty: the script ignores old commands
        write_cam(io_dir, ZERO)
        write_fly(io_dir, state["fly"])
    threading.Thread(target=watchdog, args=(io_dir,), daemon=True).start()

    # physical console (Teensy over USB serial)
    global bridge
    import sys
    if HERE not in sys.path:          # python -I does not add the script's folder
        sys.path.insert(0, HERE)
    from teensy_bridge import TeensyBridge

    def on_command(action):
        with lock:
            issue_command(io_dir, action, "console")

    def on_stick(cam, fly):
        with lock:
            state["cam_stick"] = cam
            state["fly_console"] = fly
            update_cam(io_dir)
            update_fly(io_dir)

    bridge = TeensyBridge(os.path.join(HERE, "console_config.json"), on_command, on_stick)
    bridge.start()
    print(f"Astron console server on http://127.0.0.1:{args.port}")
    print(f"  touch panel : http://127.0.0.1:{args.port}/panel")
    print(f"  operator    : http://127.0.0.1:{args.port}/operator")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
