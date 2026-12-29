"""Local-only HTTP backend for POST /api/ping on ericsharma.xyz.

Validates anonymous short messages, filters bots with a honeypot field,
enforces per-IP (salted in-memory HMAC) and global rolling rate limits, and
forwards accepted messages to the configured ntfy URL.
"""

from collections import deque
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import json
import os
from pathlib import Path
import re
import sys
import threading
import time
import urllib.error
import urllib.request

MAX_BODY_BYTES = 2048
MAX_MESSAGE_LEN = 160
PER_IP_COOLDOWN_SEC = 60
PER_IP_HOURLY_MAX = 5
GLOBAL_MIN_MAX = 5
GLOBAL_HOUR_MAX = 20
DUP_WINDOW_SEC = 300
NTFY_TIMEOUT_SEC = 6

# Strip ASCII control chars except newline (\n) and tab (\t -> space).
CTRL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")
WHITESPACE_RUN_RE = re.compile(r"[ \t]+")


def load_ntfy_url():
    cred_dir = os.environ.get("CREDENTIALS_DIRECTORY")
    if cred_dir:
        cred_path = Path(cred_dir) / "ntfy-url"
        if cred_path.exists():
            return cred_path.read_text(encoding="utf-8").strip()
    return os.environ.get("NTFY_URL", "").strip()


def extract_client_ip(headers, fallback):
    """Return the rightmost non-private/non-loopback IP from X-Forwarded-For."""
    xff = headers.get("X-Forwarded-For", "")
    candidates = [part.strip() for part in xff.split(",") if part.strip()]
    for raw in reversed(candidates):
        try:
            addr = ipaddress.ip_address(raw)
        except ValueError:
            continue
        if not (addr.is_loopback or addr.is_private or addr.is_link_local):
            return str(addr)
    if candidates:
        for raw in reversed(candidates):
            try:
                addr = ipaddress.ip_address(raw)
            except ValueError:
                continue
            if not addr.is_loopback:
                return str(addr)
    real_ip = headers.get("X-Real-IP", "").strip()
    if real_ip:
        return real_ip
    return fallback


def clean_message(raw):
    text = raw.replace("\r\n", "\n").replace("\r", "\n").replace("\t", " ")
    text = CTRL_RE.sub("", text)
    lines = [WHITESPACE_RUN_RE.sub(" ", line).strip() for line in text.split("\n")]
    return "\n".join(line for line in lines if line).strip()


class RateLimiter:
    def __init__(self, salt=None, clock=time.monotonic):
        self._salt = salt if salt is not None else os.urandom(32)
        self._clock = clock
        self._lock = threading.Lock()
        self._ip_hits = {}
        self._global_hits = deque()
        self._recent_msgs = deque()

    def hash_ip(self, ip):
        return hmac.new(self._salt, ip.encode("utf-8"), hashlib.sha256).hexdigest()[:24]

    def _prune(self, now):
        hour_ago = now - 3600
        while self._global_hits and self._global_hits[0] < hour_ago:
            self._global_hits.popleft()
        dup_cutoff = now - DUP_WINDOW_SEC
        while self._recent_msgs and self._recent_msgs[0][0] < dup_cutoff:
            self._recent_msgs.popleft()
        stale = [k for k, dq in self._ip_hits.items() if not dq or dq[-1] < hour_ago]
        for k in stale:
            del self._ip_hits[k]
        for dq in self._ip_hits.values():
            while dq and dq[0] < hour_ago:
                dq.popleft()

    def acquire(self, ip, message):
        now = self._clock()
        ip_key = self.hash_ip(ip)
        msg_key = hashlib.sha256(message.lower().encode("utf-8")).hexdigest()[:24]
        with self._lock:
            self._prune(now)

            min_ago = now - 60
            recent_global = sum(1 for ts in self._global_hits if ts >= min_ago)
            if recent_global >= GLOBAL_MIN_MAX:
                return None, 60, "Too many pings right now. Please try again in a minute."
            if len(self._global_hits) >= GLOBAL_HOUR_MAX:
                wait = max(60, int(3600 - (now - self._global_hits[0])))
                return None, wait, "Hourly ping limit reached. Please try again later."

            dq = self._ip_hits.get(ip_key)
            if dq:
                since_last = now - dq[-1]
                if since_last < PER_IP_COOLDOWN_SEC:
                    wait = max(1, int(PER_IP_COOLDOWN_SEC - since_last) + 1)
                    return None, wait, f"Easy there — wait {wait}s before sending another ping."
                if len(dq) >= PER_IP_HOURLY_MAX:
                    wait = max(60, int(3600 - (now - dq[0])))
                    return None, wait, "You’ve reached the hourly ping limit. Try again later."

            if any(mk == msg_key for _, mk in self._recent_msgs):
                return None, DUP_WINDOW_SEC, "That message was already sent recently."

            if dq is None:
                dq = deque()
                self._ip_hits[ip_key] = dq
            dq.append(now)
            self._global_hits.append(now)
            self._recent_msgs.append((now, msg_key))
            return (ip_key, msg_key, now), 0, ""

    def refund(self, token):
        if token is None:
            return
        ip_key, msg_key, ts = token
        with self._lock:
            dq = self._ip_hits.get(ip_key)
            if dq and ts in dq:
                dq.remove(ts)
                if not dq:
                    del self._ip_hits[ip_key]
            try:
                self._global_hits.remove(ts)
            except ValueError:
                pass
            try:
                self._recent_msgs.remove((ts, msg_key))
            except ValueError:
                pass


def send_ntfy(ntfy_url, message):
    req = urllib.request.Request(
        ntfy_url,
        data=message.encode("utf-8"),
        method="POST",
        headers={
            "Title": "ericsharma.xyz/ping",
            "Tags": "incoming_envelope",
            "Priority": "default",
            "Content-Type": "text/plain; charset=utf-8",
        },
    )
    with urllib.request.urlopen(req, timeout=NTFY_TIMEOUT_SEC) as resp:
        if resp.status < 200 or resp.status >= 300:
            raise RuntimeError(f"ntfy HTTP {resp.status}")


def make_handler(ntfy_url, limiter, sender=send_ntfy):
    class PingHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format, *args):
            # Intentionally silent about bodies, IPs, and secret URLs.
            return

        def _json(self, code, payload, extra_headers=None):
            body = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path.split("?", 1)[0] == "/api/ping":
                self._json(405, {"error": "Method not allowed."}, {"Allow": "POST"})
                return
            self._json(404, {"error": "Not found."})

        def do_POST(self):
            if self.path.split("?", 1)[0] != "/api/ping":
                self._json(404, {"error": "Not found."})
                return

            ctype = self.headers.get("Content-Type", "")
            if not ctype.lower().startswith("application/json"):
                self._json(415, {"error": "Expected application/json."})
                return

            raw_len = self.headers.get("Content-Length")
            if raw_len is None:
                self._json(411, {"error": "Content-Length required."})
                return
            try:
                length = int(raw_len)
            except ValueError:
                self._json(400, {"error": "Invalid Content-Length."})
                return
            if length <= 0:
                self._json(400, {"error": "Message cannot be empty."})
                return
            if length > MAX_BODY_BYTES:
                self._json(413, {"error": "Request body too large."})
                return

            raw_body = self.rfile.read(length)
            try:
                data = json.loads(raw_body.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                self._json(400, {"error": "Invalid JSON."})
                return

            if not isinstance(data, dict):
                self._json(400, {"error": "Invalid request."})
                return

            # Honeypot: silently accept filled hidden fields without consuming limits.
            honeypot = data.get("website")
            if isinstance(honeypot, str) and honeypot.strip():
                self._json(200, {"ok": True})
                return

            raw_msg = data.get("message")
            if not isinstance(raw_msg, str):
                self._json(400, {"error": "Message must be text."})
                return

            message = clean_message(raw_msg)
            if not message:
                self._json(400, {"error": "Please enter a message."})
                return
            if len(message) > MAX_MESSAGE_LEN:
                self._json(400, {"error": f"Keep it under {MAX_MESSAGE_LEN} characters."})
                return

            ip = extract_client_ip(self.headers, self.client_address[0])
            token, retry_after, err = limiter.acquire(ip, message)
            if token is None:
                self._json(429, {"error": err}, {"Retry-After": str(retry_after)})
                return

            try:
                sender(ntfy_url, message)
            except urllib.error.HTTPError as exc:
                limiter.refund(token)
                print(f"ericsharma-ping: ntfy rejected request (HTTP {exc.code})", file=sys.stderr, flush=True)
                self._json(502, {"error": "Could not deliver notification right now."})
                return
            except Exception as exc:
                limiter.refund(token)
                print(f"ericsharma-ping: delivery failed ({type(exc).__name__})", file=sys.stderr, flush=True)
                self._json(502, {"error": "Could not deliver notification right now."})
                return

            self._json(200, {"ok": True})

    return PingHandler


def main():
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "4218"))
    ntfy_url = load_ntfy_url()
    if not ntfy_url or not ntfy_url.startswith(("https://", "http://")):
        print("ericsharma-ping: missing or invalid ntfy URL credential", file=sys.stderr, flush=True)
        sys.exit(1)

    limiter = RateLimiter()
    server = ThreadingHTTPServer((host, port), make_handler(ntfy_url, limiter))
    print(f"ericsharma-ping: listening on {host}:{port}", file=sys.stderr, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
