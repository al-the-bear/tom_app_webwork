#!/usr/bin/env python3
"""Run the MD Browser probe on one platform and keep its result.

  python3 tool/run_probe.py <platform> [--out <file>] [--deadline <seconds>]
                            [--route 1|2]

<platform>: macos, linux, windows, ios, android, web. The probe must be built
for it first (see README.md): this script starts the built app, reads its
output, and:

  * at each `PROBE_HOLD {"panels": n}` samples the memory of the webview's
    own processes (WebKit's WebContent on macOS and the iOS simulator, WPE's
    web processes on Linux, msedgewebview2 on Windows, the WebView sandboxed
    renderer and the app on Android) — the app cannot see them;
  * at `PROBE_TAP` / `PROBE_LONGPRESS` touches the screen there (Android, by
    adb; elsewhere nobody does, and the probe records that);
  * joins the `PROBE_RESULT_PART` lines, adds the samples and writes the
    result to --out.

It stops the app once the result is in, or at the deadline (default 15
minutes). Run by a person, never scheduled.
"""

import argparse
import json
import os
import platform as host_platform
import re
import socket
import subprocess
import sys
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
APP_ID_ANDROID = "dev.tom.webwork.tom_webwork_md_probe"
APP_ID_IOS = "dev.tom.webwork.tomWebworkMdProbe"


# The processes of the webview's kind that were running before the probe
# started: they belong to other applications and are not counted.
BASELINE = set()


def _ps(pattern):
    out = subprocess.run(["ps", "-axo", "pid=,rss=,command="], capture_output=True, text=True).stdout
    for line in out.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) == 3 and parts[0].isdigit() and parts[1].isdigit() and re.search(pattern, parts[2]):
            yield int(parts[0]), int(parts[1])


def remember_baseline(pattern):
    BASELINE.update(pid for pid, _ in _ps(pattern))


def kib_sum(pattern):
    """Resident memory of the processes matching [pattern] started after the
    probe (not in BASELINE)."""
    total, count = 0, 0
    for pid, rss in _ps(pattern):
        if pid not in BASELINE:
            total += rss
            count += 1
    return {"processes": count, "rssMb": round(total / 1024)}


def windows_webview():
    out = subprocess.run(
        ["tasklist", "/FI", "IMAGENAME eq msedgewebview2.exe", "/FO", "CSV", "/NH"],
        capture_output=True, text=True).stdout
    total, count = 0, 0
    for line in out.splitlines():
        cells = [c.strip('"') for c in line.split('","')]
        if len(cells) >= 5 and cells[0].lower().startswith("msedgewebview2"):
            total += int(re.sub(r"[^0-9]", "", cells[4]) or 0)
            count += 1
    return {"processes": count, "rssMb": round(total / 1024)}


def android_memory():
    def pss(target):
        out = subprocess.run(["adb", "shell", "dumpsys", "meminfo", target],
                             capture_output=True, text=True).stdout
        m = re.search(r"TOTAL PSS:\s*(\d+)", out) or re.search(r"TOTAL\s+(\d+)", out)
        return round(int(m.group(1)) / 1024) if m else None
    procs = subprocess.run(["adb", "shell", "ps", "-A", "-o", "NAME"],
                           capture_output=True, text=True).stdout.split()
    renderers = [p for p in procs if "sandboxed_process" in p or "webview" in p.lower()]
    return {"appPssMb": pss(APP_ID_ANDROID),
            "renderers": {r: pss(r) for r in renderers[:4]}}


PATTERNS = {
    "macos": r"com\.apple\.WebKit\.(WebContent|GPU|Networking)",
    "ios": r"CoreSimulator.*com\.apple\.WebKit\.(WebContent|GPU|Networking)",
    "linux": r"WPE(Web|Network|GPU)Process",
    "web": r"Google Chrome( Helper[^/]*)?\.app/",
}

SAMPLERS = {
    "macos": lambda: kib_sum(PATTERNS["macos"]),
    "ios": lambda: kib_sum(PATTERNS["ios"]),
    "linux": lambda: kib_sum(PATTERNS["linux"]),
    "windows": windows_webview,
    "android": android_memory,
    "web": lambda: kib_sum(PATTERNS["web"]),
}


def start(platform, args, log):
    if platform == "macos":
        exe = os.path.join(ROOT, "build/macos/Build/Products/Release/tom_webwork_md_probe.app/Contents/MacOS/tom_webwork_md_probe")
        return subprocess.Popen([exe], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    if platform == "linux":
        env = dict(os.environ, DISPLAY=os.environ.get("DISPLAY", ":10"))
        exe = os.path.join(ROOT, "build/linux/x64/release/bundle/tom_webwork_md_probe")
        return subprocess.Popen([exe], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1, env=env)
    if platform == "windows":
        exe = os.path.join(ROOT, "build", "windows", "x64", "runner", "Release", "tom_webwork_md_probe.exe")
        return subprocess.Popen([exe], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    if platform == "android":
        subprocess.run(["adb", "logcat", "-c"])
        subprocess.run(["adb", "shell", "am", "force-stop", APP_ID_ANDROID])
        subprocess.run(["adb", "shell", "am", "start", "-n", f"{APP_ID_ANDROID}/.MainActivity"], check=True)
        return subprocess.Popen(["adb", "logcat", "-v", "raw", "-s", "flutter:I"], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, bufsize=1)
    if platform == "ios":
        # A Flutter app's print goes to the unified log on iOS, not stdout.
        subprocess.run(["xcrun", "simctl", "terminate", "booted", APP_ID_IOS],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        stream = subprocess.Popen(
            ["xcrun", "simctl", "spawn", "booted", "log", "stream", "--level", "debug",
             "--style", "compact", "--predicate", 'process == "Runner"'],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        time.sleep(2)
        subprocess.run(["xcrun", "simctl", "launch", "booted", APP_ID_IOS], check=True,
                       stdout=subprocess.DEVNULL)
        return stream
    if platform == "web":
        return start_web(args, log)
    raise SystemExit(f"unknown platform {platform}")


class _Lines:
    """The web build's log, posted to this server line by line."""
    def __init__(self):
        self.lines = []
        self.cond = threading.Condition()

    def add(self, line):
        with self.cond:
            self.lines.append(line)
            self.cond.notify_all()


def start_web(args, log):
    lines = _Lines()
    root = os.path.join(ROOT, "build", "web")

    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *a, **k):
            super().__init__(*a, directory=root, **k)

        def do_POST(self):
            body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode("utf-8")
            for line in body.splitlines():
                lines.add(line)
            self.send_response(204)
            self.end_headers()

        def log_message(self, *a):
            pass

    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    profile = os.path.join(args.scratch, "chrome_profile_tom_md_probe_web")
    chrome = args.chrome or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    browser = subprocess.Popen([chrome, f"--user-data-dir={profile}", "--no-first-run",
                                "--enable-precise-memory-info", "--new-window",
                                f"http://127.0.0.1:{port}/?tom_md_probe_web=1"
                                + ("&route=2" if args.route == "2" else "")],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    log(f"web: http://127.0.0.1:{port}/ in {chrome}")

    class Proc:
        """Looks like a Popen whose stdout is the posted log."""
        def __init__(self):
            self.stdout = self

        def __iter__(self):
            i = 0
            while True:
                with lines.cond:
                    while i >= len(lines.lines):
                        lines.cond.wait(5)
                        if browser.poll() is not None and i >= len(lines.lines):
                            return
                    line = lines.lines[i]
                i += 1
                yield line + "\n"

        def kill(self):
            browser.kill()
            server.shutdown()

        def wait(self, timeout=None):
            return 0

    return Proc()


def touch(platform, kind, data, log):
    if platform != "android":
        log(f"{kind} at {data}: nobody touches the screen on {platform}")
        return
    x, y = str(data["x"]), str(data["y"])
    time.sleep(1.5)
    if kind == "PROBE_TAP":
        subprocess.run(["adb", "shell", "input", "tap", x, y])
    else:
        subprocess.run(["adb", "shell", "input", "swipe", x, y, x, y, "1200"])


def keyboard_shown(platform):
    if platform != "android":
        return None
    out = subprocess.run(["adb", "shell", "dumpsys", "input_method"], capture_output=True, text=True).stdout
    m = re.search(r"mInputShown=(true|false)", out)
    return m.group(1) == "true" if m else None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("platform")
    parser.add_argument("--out")
    parser.add_argument("--deadline", type=int, default=900)
    parser.add_argument("--chrome")
    parser.add_argument("--route", default="1",
                        help="the route the build runs (its PROBE_ROUTE); the web build is told by the URL")
    parser.add_argument("--scratch", default=os.path.join(ROOT, "build", "probe_runs"))
    args = parser.parse_args()
    os.makedirs(args.scratch, exist_ok=True)
    log = lambda m: print(f"[run_probe] {m}", flush=True)

    if args.platform in PATTERNS:
        remember_baseline(PATTERNS[args.platform])
    proc = start(args.platform, args, log)
    killer = threading.Timer(args.deadline, proc.kill)
    killer.start()
    samples, result, keyboard, parts = [], None, [], {}
    try:
        for raw in proc.stdout:
            line = raw.rstrip("\n")
            at = line.find("PROBE_")
            if at < 0:
                continue
            line = line[at:]
            kind, _, rest = line.partition(" ")
            if kind == "PROBE_RESULT_PART":
                counter, _, part = rest.partition(" ")
                index, total = (int(x) for x in counter.split("/"))
                parts[index] = part
                if len(parts) == total:
                    result = json.loads("".join(parts[i] for i in range(1, total + 1)))
                    break
                continue
            print(line[:300], flush=True)
            if kind == "PROBE_HOLD":
                time.sleep(3)
                sample = {"panels": json.loads(rest)["panels"], "webview": SAMPLERS[args.platform]()}
                samples.append(sample)
                log(f"memory {sample}")
            elif kind in ("PROBE_TAP", "PROBE_LONGPRESS"):
                touch(args.platform, kind, json.loads(rest), log)
                if kind == "PROBE_TAP":
                    time.sleep(3)
                    keyboard.append({"what": json.loads(rest).get("what"),
                                     "shown": keyboard_shown(args.platform)})
    finally:
        killer.cancel()
        try:
            proc.kill()
        except Exception:
            pass
    if result is None:
        log("no PROBE_RESULT before the deadline or the app's end")
        sys.exit(1)
    result["webviewMemory"] = samples
    result["host"] = {"machine": host_platform.node(), "system": host_platform.platform()}
    if keyboard:
        result.setdefault("touch", {})["systemKeyboard"] = keyboard
    text = json.dumps(result, indent=1)
    if args.out:
        with open(args.out, "w") as f:
            f.write(text + "\n")
        log(f"result in {args.out}")
    else:
        print(text)


if __name__ == "__main__":
    main()
