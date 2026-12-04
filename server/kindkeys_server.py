#!/usr/bin/env python3
"""
KindKeys parent-alert server (Python standard library only).

    python server/kindkeys_server.py                # listens on 0.0.0.0:8787
    python server/kindkeys_server.py --port 9000 --db C:/path/kindkeys.db

Child phones POST alerts here when a flagged message is sent; parents read them in the
web dashboard (http://<this-computer's-IP>:8787/) or in the Android app's parent mode.

This is a prototype: it speaks plain HTTP. Before real use put it behind HTTPS
(e.g. a reverse proxy such as Caddy/nginx with a certificate) and host it somewhere
reachable from the internet, not just your home Wi-Fi.
"""
import argparse
import hashlib
import json
import os
import re
import secrets
import socket
import sqlite3
import threading
import time
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
STATIC = {"/": ("dashboard.html", "text/html; charset=utf-8"),
          "/dashboard.js": ("dashboard.js", "text/javascript; charset=utf-8")}
PAIRING_TTL_S = 30 * 60
RETENTION_DAYS = 30
MAX_BODY = 32 * 1024
LEVELS = {"alert", "wellbeing", "warn", "info"}
PAIR_FAIL_LIMIT = 10          # wrong pairing codes per IP ...
PAIR_FAIL_WINDOW_S = 10 * 60  # ... per 10 minutes

SCHEMA = """
PRAGMA foreign_keys = ON;
CREATE TABLE IF NOT EXISTS families(
  id TEXT PRIMARY KEY, parent_key_hash TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL,
  pairing_code TEXT, pairing_expires REAL);
CREATE TABLE IF NOT EXISTS devices(
  id TEXT PRIMARY KEY, family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE, name TEXT NOT NULL, platform TEXT NOT NULL,
  created_at TEXT NOT NULL, last_seen TEXT, status TEXT);
CREATE TABLE IF NOT EXISTS alerts(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL, client_id TEXT, level TEXT NOT NULL, score REAL, reason TEXT,
  message TEXT NOT NULL, app_package TEXT, app_name TEXT, recipient TEXT,
  occurred_at TEXT, received_at TEXT NOT NULL, UNIQUE(device_id, client_id));
CREATE INDEX IF NOT EXISTS alerts_by_family ON alerts(family_id, id);
"""


def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def h(token):
    return hashlib.sha256(token.encode()).hexdigest()


def clip(v, n):
    return v[:n] if isinstance(v, str) else None


class ApiError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


class Store:
    def __init__(self, path):
        self.path = path
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with self.db() as c:
            c.executescript(SCHEMA)

    @contextmanager
    def db(self):
        """One connection per operation: commit on success, roll back on error, always close."""
        c = sqlite3.connect(self.path, timeout=10)
        try:
            c.row_factory = sqlite3.Row
            c.execute("PRAGMA foreign_keys = ON")
            with c:
                yield c
        finally:
            c.close()

    def purge_old(self):
        cutoff = (datetime.now(timezone.utc) - timedelta(days=RETENTION_DAYS)).strftime("%Y-%m-%dT%H:%M:%SZ")
        with self.db() as c:
            c.execute("DELETE FROM alerts WHERE received_at < ?", (cutoff,))

    # ---- parents -------------------------------------------------------
    def _new_pairing_code(self, c):
        while True:
            code = f"{secrets.randbelow(10 ** 6):06d}"
            taken = c.execute("SELECT 1 FROM families WHERE pairing_code=? AND pairing_expires>?",
                              (code, time.time())).fetchone()
            if not taken:
                return code

    def create_family(self):
        fam, key = secrets.token_hex(8), "pk_" + secrets.token_urlsafe(24)
        with self.db() as c:
            code = self._new_pairing_code(c)
            c.execute("INSERT INTO families VALUES (?,?,?,?,?)",
                      (fam, h(key), now_iso(), code, time.time() + PAIRING_TTL_S))
        return {"family_id": fam, "parent_key": key, "pairing_code": code, "pairing_expires_in": PAIRING_TTL_S}

    def family_for_parent(self, key):
        with self.db() as c:
            row = c.execute("SELECT * FROM families WHERE parent_key_hash=?", (h(key),)).fetchone()
        if not row:
            raise ApiError(401, "Unknown parent key")
        return row

    def new_pairing_code(self, fam):
        with self.db() as c:
            code = self._new_pairing_code(c)
            c.execute("UPDATE families SET pairing_code=?, pairing_expires=? WHERE id=?",
                      (code, time.time() + PAIRING_TTL_S, fam))
        return {"pairing_code": code, "pairing_expires_in": PAIRING_TTL_S}

    def family_info(self, fam_row):
        with self.db() as c:
            devs = c.execute("SELECT id,name,platform,created_at,last_seen,status FROM devices WHERE family_id=? "
                             "ORDER BY created_at", (fam_row["id"],)).fetchall()
        left = (fam_row["pairing_expires"] or 0) - time.time()
        return {
            "family_id": fam_row["id"],
            "pairing_code": fam_row["pairing_code"] if left > 0 else None,
            "pairing_expires_in": int(left) if left > 0 else 0,
            "devices": [{**dict(d), "status": json.loads(d["status"]) if d["status"] else None} for d in devs],
        }

    def list_alerts(self, fam, after, limit):
        with self.db() as c:
            rows = c.execute(
                "SELECT a.id,a.level,a.score,a.reason,a.message,a.app_package,a.app_name,a.recipient,"
                "a.occurred_at,a.received_at,a.device_id,COALESCE(d.name,'(unlinked device)') AS device_name,"
                "COALESCE(d.platform,'') AS platform FROM alerts a LEFT JOIN devices d ON d.id=a.device_id "
                "WHERE a.family_id=? AND a.id>? ORDER BY a.id DESC LIMIT ?", (fam, after, limit)).fetchall()
        return [dict(r) for r in rows]

    def delete_alert(self, fam, alert_id):
        with self.db() as c:
            n = c.execute("DELETE FROM alerts WHERE id=? AND family_id=?", (alert_id, fam)).rowcount
        if not n:
            raise ApiError(404, "No such alert")

    def delete_device(self, fam, device_id):
        with self.db() as c:
            n = c.execute("DELETE FROM devices WHERE id=? AND family_id=?", (device_id, fam)).rowcount
        if not n:
            raise ApiError(404, "No such device")

    def delete_family(self, fam):
        with self.db() as c:
            c.execute("DELETE FROM alerts WHERE family_id=?", (fam,))
            c.execute("DELETE FROM devices WHERE family_id=?", (fam,))
            c.execute("DELETE FROM families WHERE id=?", (fam,))

    # ---- child devices -------------------------------------------------
    def pair(self, code, name, platform):
        with self.db() as c:
            fam = c.execute("SELECT id FROM families WHERE pairing_code=? AND pairing_expires>?",
                            (code, time.time())).fetchone()
            if not fam:
                raise ApiError(404, "That code is wrong or has expired. Ask your parent for a new one.")
            dev, token = secrets.token_hex(8), "dt_" + secrets.token_urlsafe(24)
            c.execute("INSERT INTO devices(id,family_id,token_hash,name,platform,created_at,last_seen) "
                      "VALUES (?,?,?,?,?,?,?)", (dev, fam["id"], h(token), name, platform, now_iso(), now_iso()))
        return {"device_id": dev, "device_token": token, "family_id": fam["id"]}

    def device_for_token(self, token):
        with self.db() as c:
            row = c.execute("SELECT * FROM devices WHERE token_hash=?", (h(token),)).fetchone()
        if not row:
            raise ApiError(401, "This phone is no longer linked")
        return row

    def heartbeat(self, dev, status):
        with self.db() as c:
            c.execute("UPDATE devices SET last_seen=?, status=? WHERE id=?",
                      (now_iso(), json.dumps(status)[:2000], dev["id"]))

    def add_alert(self, dev, a):
        level = a.get("level")
        message = a.get("message")
        if level not in LEVELS or not isinstance(message, str) or not message.strip():
            raise ApiError(400, "level and message are required")
        score = a.get("score")
        score = float(score) if isinstance(score, (int, float)) and 0 <= score <= 1 else None
        with self.db() as c:
            c.execute("UPDATE devices SET last_seen=? WHERE id=?", (now_iso(), dev["id"]))
            cur = c.execute(
                "INSERT OR IGNORE INTO alerts(family_id,device_id,client_id,level,score,reason,message,app_package,"
                "app_name,recipient,occurred_at,received_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                (dev["family_id"], dev["id"], clip(a.get("client_id"), 64), level, score, clip(a.get("reason"), 100),
                 message[:2000], clip(a.get("app_package"), 200), clip(a.get("app_name"), 100),
                 clip(a.get("recipient"), 100), clip(a.get("occurred_at"), 40), now_iso()))
            if cur.rowcount:
                return {"id": cur.lastrowid, "duplicate": False}
            row = c.execute("SELECT id FROM alerts WHERE device_id=? AND client_id=?",
                            (dev["id"], a.get("client_id"))).fetchone()
            return {"id": row["id"] if row else None, "duplicate": True}


class Handler(BaseHTTPRequestHandler):
    server_version = "KindKeys/1.0"
    store: Store = None
    quiet = False
    pair_failures = {}
    lock = threading.Lock()

    ROUTES = [
        ("POST", r"/api/families", "create_family"),
        ("GET", r"/api/family", "get_family"),
        ("DELETE", r"/api/family", "delete_family"),
        ("POST", r"/api/family/pairing-code", "new_code"),
        ("DELETE", r"/api/devices/(\w+)", "delete_device"),
        ("GET", r"/api/alerts", "get_alerts"),
        ("DELETE", r"/api/alerts/(\d+)", "delete_alert"),
        ("POST", r"/api/pair", "pair"),
        ("POST", r"/api/alerts", "post_alert"),
        ("POST", r"/api/heartbeat", "heartbeat"),
        ("GET", r"/healthz", "health"),
    ]

    def log_message(self, fmt, *args):  # never logs bodies (message text stays out of logs)
        if not self.quiet:
            super().log_message(fmt, *args)

    def do_GET(self):
        self.dispatch("GET")

    def do_POST(self):
        self.dispatch("POST")

    def do_DELETE(self):
        self.dispatch("DELETE")

    # ---- plumbing ----------------------------------------------------------
    def send_json(self, status, obj):
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def send_static(self, name, ctype):
        with open(os.path.join(HERE, name), "rb") as f:
            body = f.read()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; "
                         "frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n > MAX_BODY:
            raise ApiError(413, "Too large")
        if not n:
            return {}
        try:
            data = json.loads(self.rfile.read(n))
        except ValueError:
            raise ApiError(400, "Invalid JSON")
        if not isinstance(data, dict):
            raise ApiError(400, "Expected a JSON object")
        return data

    def bearer(self):
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer ") or len(auth) < 12:
            raise ApiError(401, "Missing Authorization: Bearer <key>")
        return auth[7:].strip()

    def dispatch(self, method):
        url = urlparse(self.path)
        if method == "GET" and url.path in STATIC:
            return self.send_static(*STATIC[url.path])
        for m, pattern, name in self.ROUTES:
            match = re.fullmatch(pattern, url.path)
            if m == method and match:
                try:
                    status, obj = getattr(self, "h_" + name)(parse_qs(url.query), *match.groups())
                    return self.send_json(status, obj)
                except ApiError as e:
                    return self.send_json(e.status, {"error": str(e)})
                except Exception as e:  # pragma: no cover
                    self.log_error("internal error: %r", e)
                    return self.send_json(500, {"error": "Internal error"})
        self.send_json(404, {"error": "Not found"})

    # ---- parent endpoints --------------------------------------------------
    def h_create_family(self, q):
        return 201, self.store.create_family()

    def h_get_family(self, q):
        return 200, self.store.family_info(self.store.family_for_parent(self.bearer()))

    def h_delete_family(self, q):
        self.store.delete_family(self.store.family_for_parent(self.bearer())["id"])
        return 200, {"ok": True}

    def h_new_code(self, q):
        return 200, self.store.new_pairing_code(self.store.family_for_parent(self.bearer())["id"])

    def h_delete_device(self, q, device_id):
        self.store.delete_device(self.store.family_for_parent(self.bearer())["id"], device_id)
        return 200, {"ok": True}

    def h_get_alerts(self, q):
        fam = self.store.family_for_parent(self.bearer())["id"]
        after = int((q.get("after") or ["0"])[0] or 0)
        limit = max(1, min(200, int((q.get("limit") or ["100"])[0] or 100)))
        return 200, {"alerts": self.store.list_alerts(fam, after, limit)}

    def h_delete_alert(self, q, alert_id):
        self.store.delete_alert(self.store.family_for_parent(self.bearer())["id"], int(alert_id))
        return 200, {"ok": True}

    # ---- child endpoints ---------------------------------------------------
    def h_pair(self, q):
        ip = self.client_address[0]
        with self.lock:
            recent = [t for t in self.pair_failures.get(ip, []) if t > time.time() - PAIR_FAIL_WINDOW_S]
            self.pair_failures[ip] = recent
            if len(recent) >= PAIR_FAIL_LIMIT:
                raise ApiError(429, "Too many wrong codes. Wait 10 minutes and try again.")
        b = self.body()
        code = str(b.get("code", "")).strip()
        name = (clip(b.get("device_name"), 60) or "Child's phone").strip() or "Child's phone"
        platform = b.get("platform") if b.get("platform") in ("android", "ios") else "android"
        try:
            return 201, self.store.pair(code, name, platform)
        except ApiError:
            with self.lock:
                self.pair_failures.setdefault(ip, []).append(time.time())
            raise

    def h_post_alert(self, q):
        dev = self.store.device_for_token(self.bearer())
        return 201, self.store.add_alert(dev, self.body())

    def h_heartbeat(self, q):
        dev = self.store.device_for_token(self.bearer())
        status = self.body().get("status")
        self.store.heartbeat(dev, status if isinstance(status, dict) else {})
        return 200, {"ok": True}

    def h_health(self, q):
        return 200, {"ok": True}


def lan_addresses():
    addrs = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))  # no packet is sent; this just picks the outgoing interface
        addrs.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    return sorted(addrs) or ["127.0.0.1"]


def make_server(host, port, db_path, quiet=False):
    Handler.store = Store(db_path)
    Handler.quiet = quiet
    Handler.store.purge_old()
    srv = ThreadingHTTPServer((host, port), Handler)
    srv.daemon_threads = True

    def janitor():
        while True:
            time.sleep(3600)
            Handler.store.purge_old()

    threading.Thread(target=janitor, daemon=True).start()
    return srv


def main():
    ap = argparse.ArgumentParser(description="KindKeys parent-alert server")
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=int(os.environ.get("PORT", 8787)))
    ap.add_argument("--db", default=os.path.join(HERE, "data", "kindkeys.db"))
    args = ap.parse_args()
    srv = make_server(args.host, args.port, args.db)
    print("KindKeys server running.")
    for a in lan_addresses():
        print(f"  Parent dashboard:          http://{a}:{args.port}/")
        print(f"  Server address for phones: http://{a}:{args.port}")
    print(f"  Alerts older than {RETENTION_DAYS} days are deleted automatically. Ctrl+C to stop.")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
