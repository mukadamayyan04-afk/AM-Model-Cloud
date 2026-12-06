#!/usr/bin/env python3
"""Self-hosted AM Model Cloud storage API. Python standard library only."""
from __future__ import annotations
import argparse, hashlib, hmac, json, re, secrets, shutil, sqlite3, uuid, platform
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse

APP_DIR = Path.home() / ".am-model-cloud"
DEFAULT_DATA = Path.home() / "AMModelCloud" / "data"
CONFIG = APP_DIR / "server.json"
MAX_UPLOAD = 20 * 1024 * 1024 * 1024

def utc_now():
    return datetime.now(timezone.utc).isoformat()

def safe_name(value):
    name = Path(value.replace(chr(92), "/")).name.strip()
    name = re.sub(r"[^A-Za-z0-9._ -]", "_", name).strip(" .")
    if not name or name in {".", ".."}: raise ValueError("Invalid model name")
    return name[:180]

def load_token():
    APP_DIR.mkdir(parents=True, exist_ok=True)
    if CONFIG.exists():
        token = str(json.loads(CONFIG.read_text(encoding="utf-8")).get("token", ""))
        if len(token) >= 32: return token
    token = secrets.token_urlsafe(48)
    CONFIG.write_text(json.dumps({"token": token}, indent=2), encoding="utf-8")
    try: CONFIG.chmod(0o600)
    except OSError: pass
    print("\\n=== AM MODEL CLOUD ACCESS TOKEN (keep private) ===\\n" + token + "\\nSave this token in the app. Do not share it.\\n")
    return token

def init_db(db_path):
    db_path.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(db_path) as db:
        db.execute("""CREATE TABLE IF NOT EXISTS versions (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, format TEXT NOT NULL,
          size INTEGER NOT NULL, sha256 TEXT NOT NULL, created_at TEXT NOT NULL,
          file_path TEXT NOT NULL)""")
        db.execute("CREATE INDEX IF NOT EXISTS idx_versions_name_created ON versions(name, created_at DESC)")

class Handler(BaseHTTPRequestHandler):
    server_version = "AMModelCloud/1.0"
    def log_message(self, fmt, *args): print("[%s] %s" % (self.log_date_time_string(), fmt % args))
    @property
    def data_dir(self): return self.server.data_dir
    @property
    def db_path(self): return self.server.db_path
    def send_json(self, status, payload):
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Model-Name, X-Model-Format")
        self.send_header("Access-Control-Allow-Methods", "GET, PUT, DELETE, OPTIONS")
        self.end_headers()
        self.wfile.write(raw)
    def authorized(self):
        supplied = self.headers.get("Authorization", "")
        if not hmac.compare_digest(supplied, "Bearer " + self.server.access_token):
            self.send_json(401, {"error": "Unauthorized"})
            return False
        return True
    def db_rows(self, sql, args=()):
        with sqlite3.connect(self.db_path) as db:
            db.row_factory = sqlite3.Row
            return [dict(row) for row in db.execute(sql, args).fetchall()]
    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Model-Name, X-Model-Format")
        self.send_header("Access-Control-Allow-Methods", "GET, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Max-Age", "86400")
        self.end_headers()
    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/health":
            self.send_json(200, {"ok": True, "service": "AM Model Cloud self-hosted", "storage": "local"})
            return
        if not self.authorized(): return
        if parsed.path == "/api/system/status":
            usage = shutil.disk_usage(self.data_dir)
            llama_server = shutil.which("llama-server")
            vulkan_info = shutil.which("vulkaninfo")
            self.send_json(200, {
                "device": {"platform": platform.system(), "architecture": platform.machine()},
                "storage": {"totalBytes": usage.total, "usedBytes": usage.used, "freeBytes": usage.free},
                "compute": {
                    "llamaServerInstalled": bool(llama_server),
                    "vulkanProbeInstalled": bool(vulkan_info),
                    "gpuReady": False,
                    "status": "runtime_not_configured" if not llama_server else "runtime_detected_gpu_not_verified",
                    "message": "A llama.cpp runtime or Vulkan utility being installed does not prove GPU inference is active. A compatible Vulkan build and a real inference test are still required."
                }
            })
            return
        if parsed.path == "/api/models":
            rows = self.db_rows("""SELECT v.*,(SELECT COUNT(*) FROM versions x WHERE x.name=v.name) AS version_count
              FROM versions v WHERE v.created_at=(SELECT MAX(x.created_at) FROM versions x WHERE x.name=v.name)
              ORDER BY v.name COLLATE NOCASE""")
            self.send_json(200, {"models": [{
                "id": r["name"], "name": r["name"], "format": r["format"], "size": r["size"],
                "sha256": r["sha256"], "uploadedAt": r["created_at"], "versionCount": r["version_count"],
                "latestVersionId": r["id"]} for r in rows]})
            return
        match = re.fullmatch(r"/api/models/([^/]+)/versions", parsed.path)
        if match:
            name = unquote(match.group(1))
            rows = self.db_rows("SELECT id,name,format,size,sha256,created_at FROM versions WHERE name=? ORDER BY created_at DESC", (name,))
            self.send_json(200, {"versions": [{"id":r["id"],"name":r["name"],"format":r["format"],"size":r["size"],"sha256":r["sha256"],"createdAt":r["created_at"]} for r in rows]})
            return
        match = re.fullmatch(r"/api/models/([^/]+)/download", parsed.path)
        if match:
            name = unquote(match.group(1)); version_id = parse_qs(parsed.query).get("version", [""])[0]
            rows = self.db_rows("SELECT * FROM versions WHERE name=? AND id=?", (name, version_id)) if version_id else self.db_rows("SELECT * FROM versions WHERE name=? ORDER BY created_at DESC LIMIT 1", (name,))
            if not rows: self.send_json(404, {"error":"Model version not found"}); return
            rec = rows[0]; path = Path(rec["file_path"])
            if not path.is_file(): self.send_json(404, {"error":"Stored model file is missing"}); return
            self.send_response(200); self.send_header("Content-Type","application/octet-stream")
            self.send_header("Content-Length",str(rec["size"]))
            self.send_header("Content-Disposition","attachment; filename*=UTF-8''"+quote(rec["name"]))
            self.send_header("X-Model-SHA256",rec["sha256"]); self.end_headers()
            with path.open("rb") as src:
                while chunk := src.read(1024*1024): self.wfile.write(chunk)
            return
        self.send_json(404, {"error":"Not found"})
    def do_PUT(self):
        if urlparse(self.path).path != "/api/models": self.send_json(404,{"error":"Not found"}); return
        if not self.authorized(): return
        temp_path = None
        try:
            name = safe_name(self.headers.get("X-Model-Name","model.bin"))
            size = int(self.headers.get("Content-Length","0"))
            if size <= 0 or size > MAX_UPLOAD: self.send_json(413,{"error":"Upload must be between 1 byte and 20 GiB"}); return
            fmt = (self.headers.get("X-Model-Format") or Path(name).suffix.lstrip(".") or "unknown").lower()[:24]
            version_id = str(uuid.uuid4())
            folder = self.data_dir / "models" / hashlib.sha256(name.encode("utf-8")).hexdigest()[:16]
            folder.mkdir(parents=True, exist_ok=True)
            final_path = folder / (version_id + "-" + name); temp_path = folder / (version_id + ".uploading")
            digest = hashlib.sha256(); remaining = size
            with temp_path.open("wb") as out:
                while remaining:
                    chunk = self.rfile.read(min(1024*1024, remaining))
                    if not chunk: raise ConnectionError("Upload ended before all bytes arrived")
                    out.write(chunk); digest.update(chunk); remaining -= len(chunk)
            temp_path.replace(final_path)
            with sqlite3.connect(self.db_path) as db:
                db.execute("INSERT INTO versions VALUES(?,?,?,?,?,?,?)",(version_id,name,fmt,size,digest.hexdigest(),utc_now(),str(final_path)))
            self.send_json(201,{"uploaded":True,"versionId":version_id,"name":name,"size":size,"sha256":digest.hexdigest()})
        except (ValueError,OSError,ConnectionError) as exc:
            if temp_path: temp_path.unlink(missing_ok=True)
            self.send_json(400,{"error":str(exc)})
    def do_DELETE(self):
        parsed = urlparse(self.path); match = re.fullmatch(r"/api/models/([^/]+)",parsed.path)
        if not match: self.send_json(404,{"error":"Not found"}); return
        if not self.authorized(): return
        name = unquote(match.group(1)); version_id = parse_qs(parsed.query).get("version",[""])[0]
        rows = self.db_rows("SELECT * FROM versions WHERE name=? AND id=?",(name,version_id)) if version_id else self.db_rows("SELECT * FROM versions WHERE name=?",(name,))
        if not rows: self.send_json(404,{"error":"Model or version not found"}); return
        with sqlite3.connect(self.db_path) as db:
            if version_id: db.execute("DELETE FROM versions WHERE name=? AND id=?",(name,version_id))
            else: db.execute("DELETE FROM versions WHERE name=?",(name,))
        for row in rows: Path(row["file_path"]).unlink(missing_ok=True)
        self.send_json(200,{"deleted":True,"versionsDeleted":len(rows)})

def main():
    parser=argparse.ArgumentParser(description="Run AM Model Cloud storage on Android/Termux or a computer")
    parser.add_argument("--host",default="127.0.0.1",help="127.0.0.1 for this phone only; 0.0.0.0 for trusted LAN")
    parser.add_argument("--port",type=int,default=8765); parser.add_argument("--data",type=Path,default=DEFAULT_DATA)
    args=parser.parse_args(); token=load_token(); data_dir=args.data.expanduser().resolve()
    data_dir.mkdir(parents=True,exist_ok=True); db_path=data_dir/"catalog.sqlite3"; init_db(db_path)
    server=ThreadingHTTPServer((args.host,args.port),Handler)
    server.access_token=token; server.data_dir=data_dir; server.db_path=db_path
    print(f"AM Model Cloud listening on http://{args.host}:{args.port}")
    print(f"Model data directory: {data_dir}")
    print("Keep Termux running while the app uses the server. Press Ctrl+C to stop.")
    try: server.serve_forever()
    except KeyboardInterrupt: print("\\nStopping server...")
    finally: server.server_close()

if __name__=="__main__": main()
