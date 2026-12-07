#!/usr/bin/env python3
"""Self-hosted AM Model Cloud storage API. Python standard library only."""
from __future__ import annotations
import argparse, hashlib, hmac, json, re, secrets, shutil, sqlite3, uuid, platform, subprocess, threading, time, urllib.request, urllib.error
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse
from job_queue import BackgroundJobQueue

APP_DIR = Path.home() / ".am-model-cloud"
DEFAULT_DATA = Path.home() / "AMModelCloud" / "data"
CONFIG = APP_DIR / "server.json"
MAX_UPLOAD = 20 * 1024 * 1024 * 1024
COMPUTE_PORT = 8766
COMPUTE_LOCK = threading.RLock()
COMPUTE_PROCESS = None
COMPUTE_MODEL = None
COMPUTE_DEVICE = None
COMPUTE_LAST_INFERENCE = None
COMPUTE_LOG = APP_DIR / "llama-server.log"


def run_probe(command, timeout=8):
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
        return {"available": result.returncode == 0, "output": (result.stdout + "\n" + result.stderr).strip()[-12000:]}
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {"available": False, "output": str(exc)}

def vulkan_device_name(output):
    """Return the llama.cpp Vulkan backend identifier, e.g. Vulkan0."""
    match = re.search(r"\b(Vulkan\d*)\s*[:(]", output or "", re.I)
    return match.group(1) if match else None


def llama_binary():
    configured = str(json.loads(CONFIG.read_text(encoding="utf-8")).get("llama_server", "")) if CONFIG.exists() else ""
    candidate = configured or shutil.which("llama-server") or str(Path.home() / "bin" / "llama-server")
    return candidate if Path(candidate).is_file() and Path(candidate).stat().st_mode & 0o111 else None

def compute_status():
    binary = llama_binary()
    devices = run_probe([binary, "--list-devices"], 12) if binary else {"available": False, "output": "llama-server executable not found"}
    vulkan = run_probe([shutil.which("vulkaninfo"), "--summary"], 8) if shutil.which("vulkaninfo") else {"available": False, "output": "vulkaninfo utility not found"}
    with COMPUTE_LOCK:
        process = COMPUTE_PROCESS
        running = process is not None and process.poll() is None
        return {
            "binaryFound": bool(binary), "binaryPath": binary or "",
            "vulkanProbeAvailable": vulkan["available"], "vulkanProbe": vulkan["output"][:4000],
            "deviceListAvailable": devices["available"],
            "devices": devices["output"][:8000],
            "vulkanDeviceDetected": bool(vulkan_device_name(devices["output"])),
            "vulkanDeviceName": vulkan_device_name(devices["output"]) or "",
            "runtimeDiagnostic": ("Vulkan backend device found." if vulkan_device_name(devices["output"]) else
                "No Vulkan backend device is listed. Check the Vulkan-enabled llama-server build and the phone's Vulkan driver/API level."),
            "processRunning": running, "model": COMPUTE_MODEL or "",
            "device": COMPUTE_DEVICE or "",
            "inferenceVerified": COMPUTE_LAST_INFERENCE is not None,
            "lastInference": COMPUTE_LAST_INFERENCE or "",
            "status": "inference_verified" if COMPUTE_LAST_INFERENCE else ("server_running" if running else "ready_to_configure" if binary else "runtime_missing")
        }

def find_model(name, data_dir, db_path):
    rows = []
    with sqlite3.connect(db_path) as db:
        db.row_factory = sqlite3.Row
        rows = [dict(r) for r in db.execute(
            "SELECT * FROM versions WHERE name=? ORDER BY created_at DESC LIMIT 1", (safe_name(name),)).fetchall()]
    if not rows: raise ValueError("Model not found in self-hosted model storage")
    row = rows[0]; path = Path(row["file_path"]).resolve()
    models_root = (data_dir / "models").resolve()
    if models_root not in path.parents or not path.is_file(): raise ValueError("Model path is outside the model vault or missing")
    if path.suffix.lower() != ".gguf": raise ValueError("Vulkan llama.cpp worker currently accepts GGUF models only")
    return row, path

def start_compute(model_name, data_dir, db_path):
    global COMPUTE_PROCESS, COMPUTE_MODEL, COMPUTE_DEVICE, COMPUTE_LAST_INFERENCE
    binary = llama_binary()
    if not binary: raise RuntimeError("llama-server not installed. Install a build with Vulkan backend enabled first.")
    devices = run_probe([binary, "--list-devices"], 15)
    device = vulkan_device_name(devices["output"])
    if not devices["available"] or not device:
        detail = devices["output"][:1200] or "No device details returned."
        raise RuntimeError("No Vulkan device was reported by llama-server --list-devices. CPU fallback is not labelled as GPU. Runtime output: " + detail)
    row, model_path = find_model(model_name, data_dir, db_path)
    with COMPUTE_LOCK:
        if COMPUTE_PROCESS is not None and COMPUTE_PROCESS.poll() is None:
            raise RuntimeError("A compute worker is already running. Stop it before changing the model.")
        COMPUTE_LOG.parent.mkdir(parents=True, exist_ok=True)
        log = COMPUTE_LOG.open("ab")
        try:
            COMPUTE_PROCESS = subprocess.Popen([
                binary, "--model", str(model_path), "--host", "127.0.0.1", "--port", str(COMPUTE_PORT),
                "--device", device, "--n-gpu-layers", "99", "--ctx-size", "1024"
            ], stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, cwd=str(model_path.parent))
        finally:
            log.close()
        COMPUTE_MODEL = row["name"]; COMPUTE_DEVICE = device; COMPUTE_LAST_INFERENCE = None
    deadline = time.time() + 45
    while time.time() < deadline:
        if COMPUTE_PROCESS.poll() is not None:
            raise RuntimeError("llama-server exited during startup. Check the worker log; GPU memory or backend compatibility may be insufficient.")
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{COMPUTE_PORT}/health", timeout=2) as response:
                if response.status == 200: return {"started": True, "model": COMPUTE_MODEL, "device": device}
        except (OSError, urllib.error.URLError): time.sleep(1)
    raise RuntimeError("llama-server did not become healthy within 45 seconds")

def stop_compute():
    global COMPUTE_PROCESS, COMPUTE_MODEL, COMPUTE_DEVICE
    with COMPUTE_LOCK:
        if COMPUTE_PROCESS is not None and COMPUTE_PROCESS.poll() is None:
            COMPUTE_PROCESS.terminate()
            try: COMPUTE_PROCESS.wait(timeout=8)
            except subprocess.TimeoutExpired:
                COMPUTE_PROCESS.kill(); COMPUTE_PROCESS.wait(timeout=4)
        COMPUTE_PROCESS = None; COMPUTE_MODEL = None; COMPUTE_DEVICE = None
    return {"stopped": True}

def run_inference(prompt):
    global COMPUTE_LAST_INFERENCE
    if not isinstance(prompt, str) or not prompt.strip() or len(prompt) > 4000:
        raise ValueError("Prompt must contain 1 to 4000 characters")
    with COMPUTE_LOCK:
        if COMPUTE_PROCESS is None or COMPUTE_PROCESS.poll() is not None:
            raise RuntimeError("Start a Vulkan model worker before running inference")
    body = json.dumps({"messages":[{"role":"user","content":prompt}],"max_tokens":96,"temperature":0.2,"stream":False}).encode()
    req = urllib.request.Request(f"http://127.0.0.1:{COMPUTE_PORT}/v1/chat/completions", data=body,
        headers={"Content-Type":"application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=120) as response: result = json.loads(response.read().decode())
    except (OSError, urllib.error.URLError) as exc: raise RuntimeError(f"Inference request failed: {exc}") from exc
    choices = result.get("choices") or []
    answer = choices[0].get("message", {}).get("content", "") if choices else ""
    if not answer: raise RuntimeError("Inference returned no generated text")
    COMPUTE_LAST_INFERENCE = utc_now()
    return {"ok": True, "model": COMPUTE_MODEL, "device": COMPUTE_DEVICE, "answer": answer,
        "usage": result.get("usage", {})}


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
        db.execute("CREATE INDEX IF NOT EXISTS idx_versions_name_created_id ON versions(name, created_at DESC, id DESC)")
        db.execute("CREATE INDEX IF NOT EXISTS idx_versions_created_id ON versions(created_at DESC, id DESC)")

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
        started = time.perf_counter()
        with sqlite3.connect(self.db_path) as db:
            db.row_factory = sqlite3.Row
            rows = [dict(row) for row in db.execute(sql, args).fetchall()]
        print(json.dumps({"event":"sql_query","endpoint":urlparse(self.path).path,
          "query_count":1,"duration_ms":round((time.perf_counter()-started)*1000,2)}))
        return rows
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
            self.send_json(200, {
                "device": {"platform": platform.system(), "architecture": platform.machine()},
                "storage": {"totalBytes": usage.total, "usedBytes": usage.used, "freeBytes": usage.free},
                "compute": compute_status()
            })
            return
        if parsed.path == "/api/compute/status":
            self.send_json(200, compute_status()); return
        if parsed.path == "/api/models":
            query = parse_qs(parsed.query)
            limit = max(1, min(100, int(query.get("limit", ["26"])[0])))
            search = query.get("q", [""])[0].strip()
            cursor = query.get("cursor", [""])[0]
            where = ["1=1"]; args = []
            if search:
                where.append("name LIKE ?"); args.append("%" + search + "%")
            if cursor:
                try:
                    marker = json.loads(__import__("base64").urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)))
                    last_name = str(marker["name"])
                    where.append("(name COLLATE NOCASE > ? OR (name COLLATE NOCASE = ? AND name > ?))")
                    args.extend([last_name, last_name, last_name])
                except Exception as exc: raise ValueError("Invalid pagination cursor") from exc
            args.append(limit + 1)
            sql = """WITH selected_names AS (
              SELECT name FROM versions WHERE """ + " AND ".join(where) + """
              GROUP BY name ORDER BY name COLLATE NOCASE,name LIMIT ?
            ), counts AS (
              SELECT v.name,COUNT(*) AS version_count FROM versions v
              JOIN selected_names n ON n.name=v.name GROUP BY v.name
            ), ranked AS (
              SELECT v.*,ROW_NUMBER() OVER(PARTITION BY v.name ORDER BY v.created_at DESC,v.id DESC) AS rn
              FROM versions v JOIN selected_names n ON n.name=v.name
            )
            SELECT r.*,c.version_count FROM ranked r JOIN counts c ON c.name=r.name
            WHERE r.rn=1 ORDER BY r.name COLLATE NOCASE,r.name"""
            rows = self.db_rows(sql, args)
            has_more = len(rows) > limit
            rows = rows[:limit]
            next_cursor = None
            if has_more and rows:
                import base64
                next_cursor = base64.urlsafe_b64encode(json.dumps({"name": rows[-1]["name"]}).encode()).decode().rstrip("=")
            self.send_json(200, {"models": [{
                "id": r["name"], "name": r["name"], "format": r["format"], "size": r["size"],
                "sha256": r["sha256"], "uploadedAt": r["created_at"], "versionCount": r["version_count"],
                "latestVersionId": r["id"]} for r in rows],
                "nextCursor": next_cursor, "hasMore": has_more, "pageSize": limit})
            return
        match = re.fullmatch(r"/api/models/([^/]+)/versions", parsed.path)
        if match:
            name = unquote(match.group(1)); query = parse_qs(parsed.query)
            limit = max(1, min(100, int(query.get("limit", ["26"])[0])))
            cursor = query.get("cursor", [""])[0]
            condition = "name=?"; args = [name]
            if cursor:
                try:
                    marker = json.loads(__import__("base64").urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)))
                    created_at, version_id = marker["createdAt"], marker["id"]
                    condition += " AND (created_at < ? OR (created_at = ? AND id < ?))"
                    args.extend([created_at, created_at, version_id])
                except Exception as exc: raise ValueError("Invalid pagination cursor") from exc
            rows = self.db_rows("SELECT id,name,format,size,sha256,created_at FROM versions WHERE " + condition + " ORDER BY created_at DESC,id DESC LIMIT ?", args + [limit + 1])
            has_more = len(rows) > limit; rows = rows[:limit]
            next_cursor = None
            if has_more and rows:
                import base64
                next_cursor = base64.urlsafe_b64encode(json.dumps({"createdAt":rows[-1]["created_at"],"id":rows[-1]["id"]}).encode()).decode().rstrip("=")
            self.send_json(200, {"versions": [{"id":r["id"],"name":r["name"],"format":r["format"],"size":r["size"],"sha256":r["sha256"],"createdAt":r["created_at"]} for r in rows],
              "nextCursor":next_cursor,"hasMore":has_more,"pageSize":limit})
            return
        job_match = re.fullmatch(r"/api/jobs/([0-9a-fA-F-]{36})", parsed.path)
        if job_match:
            job = self.server.job_queue.get(job_match.group(1))
            if job is None: self.send_json(404, {"error":"Job not found"}); return
            self.send_json(200, {"job":job}); return
        if parsed.path == "/api/jobs":
            self.send_json(200, {"jobs":self.server.job_queue.recent(26)}); return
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
    def do_POST(self):
        parsed = urlparse(self.path)
        if not self.authorized(): return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length > 8192: self.send_json(413, {"error":"Request too large"}); return
            payload = json.loads(self.rfile.read(length).decode("utf-8")) if length else {}
            if parsed.path == "/api/compute/start":
                job_id = self.server.job_queue.enqueue("compute_start", {"model":str(payload.get("model", ""))})
                self.send_json(202, {"jobId":job_id,"status":"queued"}); return
            if parsed.path == "/api/compute/stop":
                self.send_json(200, stop_compute()); return
            if parsed.path == "/api/compute/infer":
                prompt = payload.get("prompt")
                if not isinstance(prompt,str) or not prompt.strip() or len(prompt)>4000:
                    self.send_json(400, {"error":"Prompt must contain 1 to 4000 characters"}); return
                job_id = self.server.job_queue.enqueue("compute_infer", {"prompt":prompt})
                self.send_json(202, {"jobId":job_id,"status":"queued"}); return
            retry_match = re.fullmatch(r"/api/jobs/([0-9a-fA-F-]{36})/retry",parsed.path)
            if retry_match:
                if not self.server.job_queue.retry(retry_match.group(1)):
                    self.send_json(409, {"error":"Only failed jobs can be retried"}); return
                self.send_json(202, {"jobId":retry_match.group(1),"status":"queued"}); return
            self.send_json(404, {"error":"Not found"})
        except (ValueError, RuntimeError, OSError, json.JSONDecodeError) as exc:
            self.send_json(400, {"error":str(exc)})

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
    def execute_job(job_type, payload):
        if job_type == "compute_start":
            return start_compute(str(payload.get("model","")), data_dir, db_path)
        if job_type == "compute_infer":
            return run_inference(payload.get("prompt"))
        raise ValueError("Unsupported job type")
    server.job_queue=BackgroundJobQueue(db_path, execute_job)
    print(f"AM Model Cloud listening on http://{args.host}:{args.port}")
    print(f"Model data directory: {data_dir}")
    print("Keep Termux running while the app uses the server. Press Ctrl+C to stop.")
    try: server.serve_forever()
    except KeyboardInterrupt: print("\\nStopping server...")
    finally: server.server_close()

if __name__=="__main__": main()
