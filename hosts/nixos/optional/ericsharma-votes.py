"""Local-only HTTP API for rendition voting on ericsharma.xyz backed by PostgreSQL.

Routes (all under = /api/votes via nginx on 127.0.0.1:4219):
  GET    /api/votes               -> aggregate counts + caller's own vote(s)
  POST   /api/votes               -> cast/change one vote per section (+ optional email)
  DELETE /api/votes?section=...   -> remove caller's vote in a section

Duplicate prevention:
  - HttpOnly Secure SameSite=Lax random cookie (`es_voter`, set only on POST)
  - Persistent salted HMAC-SHA256 of client IP + User-Agent (for cookie-cleared/incognito votes)
  - Optional email hashed with the same persistent salt (so two people sharing an IP/UA who
    provide different emails still each get their own vote, and the same email updates cleanly)

Raw emails, IPs, and voter tokens are never returned publicly or logged.
"""

from collections import deque
import hashlib
import hmac
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import psycopg

# Keep in sync with SECTIONS in ericsharma.xyz/renderings/index.js.
VALID_MODELS = {
    "pixels": ("opus-5.5", "opus-5.6", "helium", "gpt-6.3-astra"),
    "clay": ("clay-opus-5.6", "clay-gpt-6.3-astra", "clay-helium"),
}
ALL_MODELS = [m for models in VALID_MODELS.values() for m in models]

MAX_BODY_BYTES = 4096
MAX_EMAIL_LEN = 254
COOKIE_NAME = "es_voter"
COOKIE_MAX_AGE = 365 * 24 * 3600
EMAIL_RE = re.compile(r"^[^@\s<>()]+@[^@\s<>()]+\.[^@\s<>()]{2,}$")
CTRL_RE = re.compile(r"[\x00-\x1f\x7f]")
TOKEN_RE = re.compile(r"^[0-9a-f]{32,64}$")

PER_IP_MIN_MAX = 15
PER_IP_HOUR_MAX = 60
GLOBAL_MIN_MAX = 60
NTFY_TIMEOUT_SEC = 5

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS votes (
  id BIGSERIAL PRIMARY KEY,
  section TEXT NOT NULL CHECK (section IN ('pixels', 'clay')),
  model_id TEXT NOT NULL,
  voter_id TEXT NOT NULL,
  fp_hash TEXT NOT NULL,
  email TEXT,
  email_hash TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (section, voter_id)
);
CREATE INDEX IF NOT EXISTS votes_section_model_idx ON votes (section, model_id);
CREATE INDEX IF NOT EXISTS votes_section_fp_idx ON votes (section, fp_hash);
CREATE INDEX IF NOT EXISTS votes_section_email_idx ON votes (section, email_hash) WHERE email_hash IS NOT NULL;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'grafana') THEN
    GRANT SELECT ON TABLE votes TO "grafana";
  END IF;
END $$;
"""


def read_credential(name, env_fallback):
    cred_dir = os.environ.get("CREDENTIALS_DIRECTORY")
    if cred_dir:
        p = Path(cred_dir) / name
        if p.exists():
            return p.read_text(encoding="utf-8").strip()
    return os.environ.get(env_fallback, "").strip()


def extract_client_ip(headers, fallback):
    xff = headers.get("X-Forwarded-For", "")
    candidates = [part.strip() for part in xff.split(",") if part.strip()]
    for raw in reversed(candidates):
        try:
            addr = ipaddress.ip_address(raw)
        except ValueError:
            continue
        if not (addr.is_loopback or addr.is_private or addr.is_link_local):
            return str(addr)
    for raw in reversed(candidates):
        try:
            addr = ipaddress.ip_address(raw)
        except ValueError:
            continue
        if not addr.is_loopback:
            return str(addr)
    real_ip = headers.get("X-Real-IP", "").strip()
    return real_ip or fallback


def hmac_hex(salt, value):
    return hmac.new(salt, value.encode("utf-8"), hashlib.sha256).hexdigest()


def parse_voter_cookie(headers):
    raw = headers.get("Cookie", "")
    if not raw:
        return None
    jar = SimpleCookie()
    try:
        jar.load(raw)
    except Exception:
        return None
    morsel = jar.get(COOKIE_NAME)
    if not morsel:
        return None
    val = morsel.value.strip().lower()
    return val if TOKEN_RE.match(val) else None


def normalize_email(raw):
    if raw is None:
        return None, None
    if not isinstance(raw, str):
        return None, "Email must be text."
    text = CTRL_RE.sub("", raw).strip().lower()
    if not text:
        return None, None
    if len(text) > MAX_EMAIL_LEN or not EMAIL_RE.match(text):
        return None, "Please enter a valid email address, or leave it blank."
    return text, None


class RateLimiter:
    def __init__(self, salt, clock=time.monotonic):
        self._salt = salt
        self._clock = clock
        self._lock = threading.Lock()
        self._ip_hits = {}
        self._global_hits = deque()

    def allow(self, ip):
        now = self._clock()
        hour_ago = now - 3600
        min_ago = now - 60
        ip_key = hmac_hex(self._salt, f"rl:{ip}")[:24]
        with self._lock:
            while self._global_hits and self._global_hits[0] < min_ago:
                self._global_hits.popleft()
            if len(self._global_hits) >= GLOBAL_MIN_MAX:
                return False, 60, "Too many votes right now. Please try again in a minute."

            stale = [k for k, dq in self._ip_hits.items() if not dq or dq[-1] < hour_ago]
            for k in stale:
                del self._ip_hits[k]
            dq = self._ip_hits.get(ip_key)
            if dq:
                while dq and dq[0] < hour_ago:
                    dq.popleft()
                recent = sum(1 for ts in dq if ts >= min_ago)
                if recent >= PER_IP_MIN_MAX:
                    return False, 60, "Slow down a bit before changing your vote again."
                if len(dq) >= PER_IP_HOUR_MAX:
                    return False, 300, "Hourly vote limit reached. Try again later."
            else:
                dq = deque()
                self._ip_hits[ip_key] = dq
            dq.append(now)
            self._global_hits.append(now)
            return True, 0, ""


def send_ntfy_async(ntfy_url, section, model_id, previous_model, email):
    if not ntfy_url:
        return
    who = email if email else "anonymous"
    verb = "changed vote" if previous_model else "voted"
    extra = f" (was {previous_model})" if previous_model else ""
    body = f"{section}: {model_id}{extra} — {who}"

    def _run():
        try:
            req = urllib.request.Request(
                ntfy_url,
                data=body.encode("utf-8"),
                method="POST",
                headers={
                    "Title": f"ericsharma.xyz · {verb}",
                    "Tags": "ballot_box",
                    "Priority": "low",
                    "Content-Type": "text/plain; charset=utf-8",
                },
            )
            with urllib.request.urlopen(req, timeout=NTFY_TIMEOUT_SEC):
                pass
        except Exception as exc:
            print(f"ericsharma-votes: ntfy notify failed ({type(exc).__name__})", file=sys.stderr, flush=True)

    threading.Thread(target=_run, daemon=True).start()


def ensure_schema(dsn):
    with psycopg.connect(dsn, autocommit=True) as conn:
        with conn.cursor() as cur:
            cur.execute(SCHEMA_SQL)


def query_state(cur, voter_hash, fp_hash):
    counts = {m: 0 for m in ALL_MODELS}
    cur.execute("SELECT model_id, COUNT(*) FROM votes GROUP BY model_id")
    for model_id, n in cur.fetchall():
        if model_id in counts:
            counts[model_id] = int(n)

    mine = {"pixels": None, "clay": None}
    has_email = {"pixels": False, "clay": False}

    # Prefer the caller's cookie; fall back to anonymous IP+UA hash match.
    for section in VALID_MODELS:
        row = None
        if voter_hash:
            cur.execute(
                "SELECT model_id, (email IS NOT NULL) FROM votes WHERE section = %s AND voter_id = %s",
                (section, voter_hash),
            )
            row = cur.fetchone()
        if row is None and fp_hash:
            cur.execute(
                "SELECT model_id, FALSE FROM votes WHERE section = %s AND fp_hash = %s AND email_hash IS NULL ORDER BY updated_at DESC LIMIT 1",
                (section, fp_hash),
            )
            row = cur.fetchone()
        if row:
            mine[section] = row[0]
            has_email[section] = bool(row[1])

    return {"counts": counts, "mine": mine, "hasEmail": has_email}


def upsert_vote(conn, section, model_id, voter_hash, fp_hash, email, email_hash):
    """Insert or update one vote per section. Returns (previous_model_or_None, changed)."""
    with conn.cursor() as cur:
        existing = None
        # 1. Cookie match
        cur.execute(
            "SELECT id, model_id, email, email_hash FROM votes WHERE section = %s AND voter_id = %s",
            (section, voter_hash),
        )
        existing = cur.fetchone()

        # 2. Email match (if email supplied and cookie didn't already match)
        if existing is None and email_hash is not None:
            cur.execute(
                "SELECT id, model_id, email, email_hash FROM votes WHERE section = %s AND email_hash = %s ORDER BY updated_at DESC LIMIT 1",
                (section, email_hash),
            )
            existing = cur.fetchone()

        # 3. Anonymous IP+UA fallback (only matches anonymous votes so two identified users on one Wi-Fi don't collide)
        if existing is None and email_hash is None:
            cur.execute(
                "SELECT id, model_id, email, email_hash FROM votes WHERE section = %s AND fp_hash = %s AND email_hash IS NULL ORDER BY updated_at DESC LIMIT 1",
                (section, fp_hash),
            )
            existing = cur.fetchone()

        if existing is None:
            cur.execute(
                """
                INSERT INTO votes (section, model_id, voter_id, fp_hash, email, email_hash)
                VALUES (%s, %s, %s, %s, %s, %s)
                """,
                (section, model_id, voter_hash, fp_hash, email, email_hash),
            )
            return None, True

        row_id, prev_model, prev_email, prev_email_hash = existing
        # Keep existing email if user simply switched choice with the blank field? Only overwrite when provided,
        # unless the caller explicitly clears email (handled via clearEmail flag in the handler).
        new_email = email if email is not None else prev_email
        new_email_hash = email_hash if email_hash is not None else prev_email_hash

        # If moving voter_id onto a row matched by email/fp, avoid UNIQUE (section, voter_id) collisions.
        cur.execute(
            "DELETE FROM votes WHERE section = %s AND voter_id = %s AND id <> %s",
            (section, voter_hash, row_id),
        )
        cur.execute(
            """
            UPDATE votes
               SET model_id = %s,
                   voter_id = %s,
                   fp_hash = %s,
                   email = %s,
                   email_hash = %s,
                   updated_at = NOW()
             WHERE id = %s
            """,
            (model_id, voter_hash, fp_hash, new_email, new_email_hash, row_id),
        )
        return prev_model, (prev_model != model_id)


def make_handler(dsn, salt, limiter, ntfy_url="", cookie_secure=True, notify=send_ntfy_async):
    def make_cookie(token):
        parts = [
            f"{COOKIE_NAME}={token}",
            f"Max-Age={COOKIE_MAX_AGE}",
            "Path=/",
            "HttpOnly",
            "SameSite=Lax",
        ]
        if cookie_secure:
            parts.append("Secure")
        return "; ".join(parts)

    class VoteHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format, *args):
            # Never log raw IPs, cookies, emails, or secret URLs.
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

        def _caller(self):
            ip = extract_client_ip(self.headers, self.client_address[0])
            ua = self.headers.get("User-Agent", "")[:300]
            fp_hash = hmac_hex(salt, f"fp:{ip}|{ua}")
            cookie_tok = parse_voter_cookie(self.headers)
            voter_hash = hmac_hex(salt, f"vid:{cookie_tok}") if cookie_tok else None
            return ip, fp_hash, cookie_tok, voter_hash

        def do_GET(self):
            if self.path.split("?", 1)[0] != "/api/votes":
                self._json(404, {"error": "Not found."})
                return
            _, fp_hash, _, voter_hash = self._caller()
            try:
                with psycopg.connect(dsn) as conn:
                    with conn.cursor() as cur:
                        state = query_state(cur, voter_hash, fp_hash)
            except Exception as exc:
                print(f"ericsharma-votes: GET failed ({type(exc).__name__})", file=sys.stderr, flush=True)
                self._json(500, {"error": "Could not load votes right now."})
                return
            self._json(200, state)

        def do_POST(self):
            if self.path.split("?", 1)[0] != "/api/votes":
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
            if length <= 0 or length > MAX_BODY_BYTES:
                self._json(413 if length > MAX_BODY_BYTES else 400, {"error": "Invalid request size."})
                return

            try:
                data = json.loads(self.rfile.read(length).decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                self._json(400, {"error": "Invalid JSON."})
                return
            if not isinstance(data, dict):
                self._json(400, {"error": "Invalid request."})
                return

            # Honeypot: silently succeed without touching the database.
            hp = data.get("website")
            if isinstance(hp, str) and hp.strip():
                self._json(200, {"ok": True})
                return

            section = data.get("section")
            model_id = data.get("model")
            if section not in VALID_MODELS or model_id not in VALID_MODELS[section]:
                self._json(400, {"error": "Unknown rendition."})
                return

            email, email_err = normalize_email(data.get("email"))
            if email_err:
                self._json(400, {"error": email_err})
                return
            clear_email = bool(data.get("clearEmail"))
            if clear_email:
                email = None
            email_hash = hmac_hex(salt, f"em:{email}") if email else None

            ip, fp_hash, cookie_tok, voter_hash = self._caller()
            ok, retry_after, err = limiter.allow(ip)
            if not ok:
                self._json(429, {"error": err}, {"Retry-After": str(retry_after)})
                return

            new_cookie = None
            if not cookie_tok:
                cookie_tok = secrets.token_hex(24)
                voter_hash = hmac_hex(salt, f"vid:{cookie_tok}")
                new_cookie = make_cookie(cookie_tok)

            try:
                with psycopg.connect(dsn) as conn:
                    if clear_email:
                        with conn.cursor() as cur:
                            cur.execute(
                                "UPDATE votes SET email = NULL, email_hash = NULL WHERE section = %s AND voter_id = %s",
                                (section, voter_hash),
                            )
                    prev_model, changed = upsert_vote(
                        conn, section, model_id, voter_hash, fp_hash, email, email_hash
                    )
                    with conn.cursor() as cur:
                        state = query_state(cur, voter_hash, fp_hash)
                    conn.commit()
            except Exception as exc:
                print(f"ericsharma-votes: POST failed ({type(exc).__name__})", file=sys.stderr, flush=True)
                self._json(500, {"error": "Could not save your vote right now."})
                return

            if changed:
                notify(ntfy_url, section, model_id, prev_model, email)

            extra = {"Set-Cookie": new_cookie} if new_cookie else None
            self._json(200, state, extra)

        def do_DELETE(self):
            parsed = urllib.parse.urlsplit(self.path)
            if parsed.path != "/api/votes":
                self._json(404, {"error": "Not found."})
                return
            qs = urllib.parse.parse_qs(parsed.query)
            section = (qs.get("section") or [""])[0]
            if section not in VALID_MODELS:
                self._json(400, {"error": "Unknown section."})
                return

            ip, fp_hash, _, voter_hash = self._caller()
            ok, retry_after, err = limiter.allow(ip)
            if not ok:
                self._json(429, {"error": err}, {"Retry-After": str(retry_after)})
                return

            try:
                with psycopg.connect(dsn) as conn:
                    with conn.cursor() as cur:
                        deleted = 0
                        if voter_hash:
                            cur.execute("DELETE FROM votes WHERE section = %s AND voter_id = %s", (section, voter_hash))
                            deleted = cur.rowcount
                        if deleted == 0:
                            cur.execute(
                                "DELETE FROM votes WHERE section = %s AND fp_hash = %s AND email_hash IS NULL",
                                (section, fp_hash),
                            )
                        state = query_state(cur, voter_hash, fp_hash)
                    conn.commit()
            except Exception as exc:
                print(f"ericsharma-votes: DELETE failed ({type(exc).__name__})", file=sys.stderr, flush=True)
                self._json(500, {"error": "Could not remove your vote right now."})
                return

            self._json(200, state)

    return VoteHandler


def main():
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "4219"))
    dsn = os.environ.get("DATABASE_URL", "dbname=ericsharma-votes user=ericsharma-votes host=/run/postgresql")
    cookie_secure = os.environ.get("COOKIE_SECURE", "1") != "0"

    raw_salt = read_credential("vote-salt", "VOTE_SALT")
    if len(raw_salt) < 32:
        print("ericsharma-votes: missing or short vote-salt credential", file=sys.stderr, flush=True)
        sys.exit(1)
    salt = raw_salt.encode("utf-8")
    ntfy_url = read_credential("ntfy-url", "NTFY_URL")

    ensure_schema(dsn)
    limiter = RateLimiter(salt)
    server = ThreadingHTTPServer((host, port), make_handler(dsn, salt, limiter, ntfy_url, cookie_secure))
    print(f"ericsharma-votes: listening on {host}:{port}", file=sys.stderr, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
