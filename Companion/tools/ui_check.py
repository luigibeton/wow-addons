#!/usr/bin/env python3
"""DOM check of the launcher window in a headless Chromium (Chrome, Edge, Chromium), driven over
the DevTools protocol with real mouse clicks and key presses. Standard library only.

usage: ui_check.py <browser> <page-url> [<shots-dir>]

Feedback dialog, "Inhalt anzeigen" of the Questbond SavedVariables (FB-E0C9-7XY6-74TP-14ZV:
the click hid the form and left only the dark overlay, Escape did nothing):
  - the click opens the content in its own dialog with a close button, readable, inside the window;
  - nowhere an empty overlay: the middle of the window is a dialog, never the bare overlay;
  - Escape and the close buttons close the topmost dialog, at every step.
Prints OK/FAIL lines, exits 1 on a failure. Screenshots before and after the click go to
<shots-dir> (feedback-vorher.png, feedback-nachher.png).
"""
import base64
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request


class CDP:
    """Minimal WebSocket client (RFC 6455, client frames masked) for one DevTools target."""

    def __init__(self, ws_url):
        host_port, path = ws_url[len("ws://"):].split("/", 1)
        host, port = host_port.split(":")
        self.s = socket.create_connection((host, int(port)), timeout=30)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\n"
                        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        head = b""
        while b"\r\n\r\n" not in head:
            chunk = self.s.recv(1)
            if not chunk:
                raise RuntimeError("websocket handshake failed")
            head += chunk
        if b" 101 " not in head.split(b"\r\n", 1)[0]:
            raise RuntimeError("websocket handshake: " + head.decode(errors="replace"))
        self.n = 0

    def _read(self, n):
        b = b""
        while len(b) < n:
            chunk = self.s.recv(n - len(b))
            if not chunk:
                raise RuntimeError("websocket closed")
            b += chunk
        return b

    def _frame(self):
        b0, b1 = self._read(2)
        ln = b1 & 0x7F
        if ln == 126:
            ln = struct.unpack(">H", self._read(2))[0]
        elif ln == 127:
            ln = struct.unpack(">Q", self._read(8))[0]
        mask = self._read(4) if b1 & 0x80 else None
        data = self._read(ln)
        if mask:
            data = bytes(c ^ mask[i % 4] for i, c in enumerate(data))
        return b0 & 0x80, b0 & 0x0F, data

    def _recv(self):
        msg = b""
        while True:
            fin, op, data = self._frame()
            if op == 8:
                raise RuntimeError("websocket closed by the browser")
            if op in (9, 10):  # ping/pong
                continue
            msg += data
            if fin:
                return json.loads(msg)

    def call(self, method, **params):
        self.n += 1
        payload = json.dumps({"id": self.n, "method": method, "params": params}).encode()
        head = bytes([0x81])
        ln = len(payload)
        if ln < 126:
            head += bytes([0x80 | ln])
        elif ln < 65536:
            head += bytes([0x80 | 126]) + struct.pack(">H", ln)
        else:
            head += bytes([0x80 | 127]) + struct.pack(">Q", ln)
        mask = os.urandom(4)
        self.s.sendall(head + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(payload)))
        while True:
            m = self._recv()
            if m.get("id") == self.n:
                if "error" in m:
                    raise RuntimeError(f"{method}: {m['error']}")
                return m.get("result", {})


def main():
    browser, url = sys.argv[1], sys.argv[2]
    shots = sys.argv[3] if len(sys.argv) > 3 else ""
    W, H = 940, 760  # the launcher window's start size (window_windows.go)
    prof = tempfile.mkdtemp(prefix="ui-check-")
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    proc = subprocess.Popen([browser, "--headless=new", f"--remote-debugging-port={port}", f"--user-data-dir={prof}",
                             "--no-first-run", "--no-default-browser-check", "--disable-gpu", "--lang=de-DE",
                             f"--window-size={W},{H}", "about:blank"],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    fail = 0

    def ok(msg):
        print("OK   " + msg)

    def bad(msg):
        nonlocal fail
        print("FAIL " + msg)
        fail = 1

    try:
        ws = None
        for _ in range(100):
            try:
                pages = json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=2))
                ws = next(p["webSocketDebuggerUrl"] for p in pages if p.get("type") == "page")
                break
            except Exception:
                time.sleep(0.2)
        if not ws:
            print("FAIL browser did not start: " + browser)
            return 1
        c = CDP(ws)
        c.call("Emulation.setDeviceMetricsOverride", width=W, height=H, deviceScaleFactor=1, mobile=False)
        c.call("Page.enable")
        c.call("Page.navigate", url=url)

        def js(expr):
            r = c.call("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
            if "exceptionDetails" in r:
                raise RuntimeError(f"{expr}: {r['exceptionDetails']}")
            return r["result"].get("value")

        def wait(expr, what, secs=15):
            end = time.time() + secs
            while time.time() < end:
                try:
                    if js(expr):
                        return True
                except RuntimeError:
                    pass
                time.sleep(0.1)
            bad("wartet vergeblich auf: " + what)
            return False

        def click(selector):
            """Real mouse click in the middle of the element (scrolled into view first)."""
            r = js(f"""(() => {{ const e = document.querySelector({json.dumps(selector)}); if (!e) return null;
                e.scrollIntoView({{block: "center"}}); const r = e.getBoundingClientRect();
                return [r.x + r.width / 2, r.y + r.height / 2]; }})()""")
            if not r:
                raise RuntimeError("nicht gefunden: " + selector)
            for t in ("mouseMoved", "mousePressed", "mouseReleased"):
                c.call("Input.dispatchMouseEvent", type=t, x=r[0], y=r[1], button="left", clickCount=1)
            time.sleep(0.3)

        def key_escape():
            for t in ("keyDown", "keyUp"):
                c.call("Input.dispatchKeyEvent", type=t, key="Escape", code="Escape", windowsVirtualKeyCode=27)
            time.sleep(0.3)

        def shot(name):
            if not shots:
                return
            os.makedirs(shots, exist_ok=True)
            data = c.call("Page.captureScreenshot", format="png")["data"]
            with open(os.path.join(shots, name), "wb") as f:
                f.write(base64.b64decode(data))
            ok("Bild " + os.path.join(shots, name))

        # What a user sees in the middle of the window: which dialog, or the bare overlay.
        CENTER = f"""(() => {{ const e = document.elementFromPoint({W // 2}, {H // 2});
            if (!e) return "nichts"; const d = e.closest(".dialog");
            if (d) return d.id || (d.parentElement && d.parentElement.id) || "dialog";
            return e.classList.contains("overlay") ? "leere Überlagerung" : "Seite"; }})()"""

        def inside(sel):
            return js(f"""(() => {{ const e = document.querySelector({json.dumps(sel)}); if (!e) return false;
                const r = e.getBoundingClientRect(); return e.offsetParent !== null && r.left >= 0 && r.right <= innerWidth + 1
                && r.top < innerHeight && r.width > 200; }})()""")

        if not wait("!document.getElementById('feedback').hidden", "Knopf 'Feedback senden'"):
            return 1
        click("#feedback")
        if not wait("document.querySelector('#fbAtts button[data-show]') !== null", "Anhangsliste"):
            return 1
        titles = js("[...document.querySelectorAll('#fbAtts .att')].map(a => a.querySelector('label span').textContent)")
        idx = next((i for i, t in enumerate(titles) if "SavedVariables Questbond" in t), -1)
        if idx < 0:
            bad(f"kein Anhang 'SavedVariables Questbond': {titles}")
            return 1
        ok(f"Anhang '{titles[idx]}' mit Knopf 'Inhalt anzeigen'")
        shot("feedback-vorher.png")

        sel = f"#fbAtts .att:nth-child({idx + 1}) button[data-show]"
        click(sel)
        if wait("!document.getElementById('fbView').hidden", "Inhaltsdialog nach dem Klick", 5):
            ok("Klick öffnet den Inhalt in einem eigenen Dialog")
        where = js(CENTER)
        (ok if where == "fbView" else bad)(f"Mitte des Fensters nach dem Klick: {where}")
        (ok if inside("#fbView .dialog") else bad)("Inhaltsdialog ganz im Fenster")
        (ok if inside("#fbForm") else bad)("Feedback-Formular bleibt im Fenster (nicht seitlich weggeschoben)")
        w = js("[document.getElementById('fb').scrollWidth, document.getElementById('fb').clientWidth]")
        (ok if w[0] <= w[1] + 1 else bad)(f"Überlagerung nicht verbreitert ({w[0]} von {w[1]} px)")
        txt = js("document.getElementById('fbViewText').textContent")
        (ok if txt.startswith("QuestbondDB = {") else bad)(f"Inhalt lesbar ({len(txt)} Zeichen)")
        lines = js("""(() => { const p = document.getElementById('fbViewText');
            return [p.scrollWidth <= p.clientWidth + 1, getComputedStyle(p).whiteSpace]; })()""")
        (ok if lines[0] else bad)(f"lange Zeilen umbrochen ({lines[1]})")
        (ok if js("document.activeElement === document.getElementById('fbViewClose')") else bad)("Fokus auf 'Schließen'")
        shot("feedback-nachher.png")

        key_escape()
        (ok if js("document.getElementById('fbView').hidden") and js(CENTER) == "fbForm" else bad)(
            f"Escape schließt nur den Inhalt, Formular wieder da ({js(CENTER)})")
        click(sel)
        click("#fbViewClose")
        (ok if js("document.getElementById('fbView').hidden") and js(CENTER) == "fbForm" else bad)(
            "'Schließen' schließt den Inhalt, Formular wieder da")
        key_escape()
        (ok if js("document.getElementById('fb').hidden") and js(CENTER) == "Seite" else bad)(
            f"Escape schließt das Feedback-Fenster, keine Überlagerung bleibt ({js(CENTER)})")
        click("#feedback")
        wait("document.querySelector('#fbAtts button[data-show]') !== null", "Anhangsliste (zweites Öffnen)")
        click(sel)
        key_escape()
        key_escape()
        (ok if js("document.getElementById('fb').hidden && document.getElementById('fbView').hidden") else bad)(
            "zweimal Escape aus dem Inhalt: alles zu")
        click("#feedback")
        wait("document.querySelector('#fbAtts button[data-show]') !== null", "Anhangsliste (drittes Öffnen)")
        click("#fbCancel")
        (ok if js("document.getElementById('fb').hidden") and js(CENTER) == "Seite" else bad)("'Abbrechen' schließt")
        return fail
    finally:
        proc.terminate()
        try:
            proc.wait(10)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(prof, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
