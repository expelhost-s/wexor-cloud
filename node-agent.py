#!/usr/bin/env python3
"""
WEXOR CLOUD - node agent
========================
Runs on a NODE server (the VPS that actually hosts the customers' LXC / KVM instances) and lets the
WEXOR CLOUD bot control that server over HTTP.

    python3 node-agent.py --api_key=KEY --port=8787 [--allow-ip=BOT_IP[,IP2,...]]

Only the Python 3 standard library is used - nothing to pip install.
Settings can also come from environment variables (this is what the systemd service uses):
    WEXOR_NODE_KEY   WEXOR_NODE_PORT   WEXOR_NODE_HOST   WEXOR_NODE_ALLOW

API (every call needs ?api_key=KEY  or the header  X-API-Key: KEY):
    GET  /api/ping                  -> {"status": "ok", ...}
    GET  /api/get_host_stats        -> {"cpu": %, "ram": %, "disk": "used/size (pct)"}
    POST /api/execute               {"command": "lxc ...", "timeout": 120}
                                    -> {"returncode": 0, "stdout": "...", "stderr": "..."}
    POST /api/get_container_stats   {"container": "name"}
                                    -> {"status", "cpu", "ram": {used,total,pct}, "disk", "uptime"}

SECURITY: /api/execute runs commands as root. Keep the API key secret and, if you can, restrict the
agent to the bot's IP address with --allow-ip (or a firewall rule).
"""
import argparse
import hmac
import ipaddress
import json
import os
import shlex
import shutil
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

VERSION = "1.0"
MAX_TIMEOUT = 7200          # the bot downloads ISOs / builds disks through this agent, so allow long jobs
DEFAULT_TIMEOUT = 120
MAX_BODY = 4 * 1024 * 1024

API_KEY = ""
ALLOW_NETS = []             # empty = any address may connect (the API key is still required)

# lxc / lxd live in /snap/bin when installed through snap
_ENV = dict(os.environ)
_ENV["PATH"] = _ENV.get("PATH", "") + ":/snap/bin:/usr/local/bin:/usr/sbin:/sbin"
_ENV["LC_ALL"] = "C"


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


# ------------------------------------------------------------------ command execution
def run_command(command, timeout):
    """`lxc ...` commands are executed directly (same quoting rules as the bot's local mode),
    everything else goes through bash so the bot can send small shell snippets."""
    command = (command or "").strip()
    if not command:
        return {"returncode": 2, "stdout": "", "stderr": "empty command"}
    try:
        if command.startswith("lxc ") or command == "lxc":
            argv = shlex.split(command)
        else:
            argv = ["bash", "-lc", command]
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, env=_ENV)
        return {"returncode": p.returncode,
                "stdout": p.stdout.decode(errors="replace").strip(),
                "stderr": p.stderr.decode(errors="replace").strip()}
    except subprocess.TimeoutExpired:
        return {"returncode": 124, "stdout": "", "stderr": "command timed out after %ss" % timeout}
    except FileNotFoundError as e:
        return {"returncode": 127, "stdout": "", "stderr": "not found: %s" % e}
    except Exception as e:  # noqa
        return {"returncode": 1, "stdout": "", "stderr": "%s: %s" % (type(e).__name__, e)}


def sh(argv, timeout=20):
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, env=_ENV)
        return p.returncode, p.stdout.decode(errors="replace")
    except Exception:
        return 1, ""


# ------------------------------------------------------------------ host stats
def _cpu_times():
    with open("/proc/stat") as f:
        parts = f.readline().split()[1:]
    vals = [int(x) for x in parts]
    idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
    return idle, sum(vals)


def host_cpu():
    try:
        i1, t1 = _cpu_times()
        time.sleep(0.5)
        i2, t2 = _cpu_times()
        dt = t2 - t1
        return round(100.0 * (1.0 - (i2 - i1) / dt), 1) if dt > 0 else 0.0
    except Exception:
        return 0.0


def host_ram():
    try:
        mem = {}
        with open("/proc/meminfo") as f:
            for line in f:
                k, v = line.split(":", 1)
                mem[k] = int(v.split()[0])
        total = mem["MemTotal"]
        avail = mem.get("MemAvailable", mem.get("MemFree", 0))
        return round(100.0 * (total - avail) / total, 1) if total else 0.0
    except Exception:
        return 0.0


def _human(n):
    for unit in ("B", "K", "M", "G", "T"):
        if n < 1024 or unit == "T":
            return ("%d%s" % (n, unit)) if unit == "B" else ("%.1f%s" % (n, unit)).replace(".0", "")
        n /= 1024.0


def host_disk():
    try:
        u = shutil.disk_usage("/")
        return "%s/%s (%d%%)" % (_human(u.used), _human(u.total), round(100.0 * u.used / u.total))
    except Exception:
        return "Unknown"


def host_stats():
    return {"cpu": host_cpu(), "ram": host_ram(), "disk": host_disk()}


# ------------------------------------------------------------------ container stats (mirrors the bot's local code)
def container_stats(name):
    out = {"status": "unknown", "cpu": 0.0, "ram": {"used": 0, "total": 0, "pct": 0.0},
           "disk": "Unknown", "uptime": "Unknown"}
    if not name or any(c in name for c in " /;&|$`'\"\\"):
        return out
    rc, text = sh(["lxc", "info", name], 20)
    for line in text.splitlines():
        if line.startswith("Status: "):
            out["status"] = line.split(": ", 1)[1].strip().lower()
            break
    if out["status"] != "running":
        return out

    rc, text = sh(["lxc", "exec", name, "--", "top", "-bn1"], 20)
    for line in text.splitlines():
        if "%Cpu(s):" in line:
            try:
                p = line.split()
                out["cpu"] = round(sum(float(p[i]) for i in (1, 3, 5, 9, 11, 13, 15)), 1)
            except Exception:
                pass
            break

    rc, text = sh(["lxc", "exec", name, "--", "free", "-m"], 20)
    lines = text.splitlines()
    if len(lines) > 1:
        try:
            p = lines[1].split()
            total, used = int(p[1]), int(p[2])
            out["ram"] = {"used": used, "total": total, "pct": (used / total * 100) if total else 0.0}
        except Exception:
            pass

    rc, text = sh(["lxc", "exec", name, "--", "df", "-h", "/"], 20)
    for line in text.splitlines():
        if "/dev/" in line and " /" in line:
            p = line.split()
            if len(p) >= 5:
                out["disk"] = "%s/%s (%s)" % (p[2], p[1], p[4])
                break

    rc, text = sh(["lxc", "exec", name, "--", "uptime"], 20)
    if text.strip():
        out["uptime"] = text.strip()
    return out


# ------------------------------------------------------------------ HTTP
class Handler(BaseHTTPRequestHandler):
    server_version = "WexorNode/" + VERSION
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):          # never log the query string: it carries the API key
        try:
            path = urlparse(self.path).path
        except Exception:
            path = "?"
        log("%s %s %s" % (self.client_address[0], self.command, path))

    def _send(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _auth(self, query):
        ip = self.client_address[0]
        if ALLOW_NETS:
            try:
                addr = ipaddress.ip_address(ip.split("%")[0])
                if addr.version == 6 and addr.ipv4_mapped:
                    addr = addr.ipv4_mapped
                if not any(addr in net for net in ALLOW_NETS):
                    self._send(403, {"detail": "IP not allowed"})
                    return False
            except ValueError:
                self._send(403, {"detail": "IP not allowed"})
                return False
        key = (query.get("api_key") or [""])[0] or self.headers.get("X-API-Key", "")
        if not API_KEY or not hmac.compare_digest(key.encode(), API_KEY.encode()):
            time.sleep(1)                       # slow down key guessing
            self._send(401, {"detail": "Invalid API key"})
            return False
        return True

    def _body(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = 0
        if n <= 0:
            return {}
        if n > MAX_BODY:
            raise ValueError("request too large")
        return json.loads(self.rfile.read(n).decode() or "{}")

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if not self._auth(q):
            return
        if u.path == "/api/ping":
            self._send(200, {"status": "ok", "node": socket.gethostname(), "version": VERSION})
        elif u.path == "/api/get_host_stats":
            self._send(200, host_stats())
        else:
            self._send(404, {"detail": "Not found"})

    def do_POST(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if not self._auth(q):
            try:                                # drain the body so the keep-alive connection stays valid
                self._body()
            except Exception:
                pass
            return
        try:
            data = self._body()
        except Exception as e:
            self._send(400, {"detail": "bad request: %s" % e})
            return
        if u.path == "/api/execute":
            try:
                timeout = max(1, min(int(data.get("timeout") or DEFAULT_TIMEOUT), MAX_TIMEOUT))
            except (TypeError, ValueError):
                timeout = DEFAULT_TIMEOUT
            # the bot waits for its own (shorter) timeout, but a job it started is always allowed to finish
            res = run_command(str(data.get("command") or ""), MAX_TIMEOUT if timeout < 600 else timeout)
            self._send(200, res)
        elif u.path == "/api/get_container_stats":
            self._send(200, container_stats(str(data.get("container") or "")))
        elif u.path == "/api/get_host_stats":
            self._send(200, host_stats())
        else:
            self._send(404, {"detail": "Not found"})


def parse_allow(text):
    nets = []
    for part in (text or "").replace(" ", "").split(","):
        if part:
            nets.append(ipaddress.ip_network(part, strict=False))
    return nets


def main():
    global API_KEY, ALLOW_NETS
    ap = argparse.ArgumentParser(description="WEXOR CLOUD node agent")
    ap.add_argument("--api_key", "--api-key", default=os.getenv("WEXOR_NODE_KEY", ""), help="shared secret the bot uses")
    ap.add_argument("--port", type=int, default=int(os.getenv("WEXOR_NODE_PORT", "8787")))
    ap.add_argument("--host", default=os.getenv("WEXOR_NODE_HOST", "0.0.0.0"))
    ap.add_argument("--allow-ip", default=os.getenv("WEXOR_NODE_ALLOW", ""),
                    help="comma separated IPs / CIDRs allowed to connect (default: any)")
    a = ap.parse_args()

    if len(a.api_key) < 16:
        sys.exit("ERROR: --api_key is required and must be at least 16 characters.")
    API_KEY = a.api_key
    try:
        ALLOW_NETS = parse_allow(a.allow_ip)
    except ValueError as e:
        sys.exit("ERROR: bad --allow-ip value: %s" % e)

    class Server(ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True
        address_family = socket.AF_INET6 if ":" in a.host else socket.AF_INET

    srv = Server((a.host, a.port), Handler)
    log("WEXOR node agent %s listening on %s:%d  (allowed IPs: %s)" % (
        VERSION, a.host, a.port, ", ".join(str(n) for n in ALLOW_NETS) or "any"))
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
