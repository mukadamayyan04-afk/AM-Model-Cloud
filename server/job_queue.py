"""Persistent SQLite-backed background jobs for AM Model Cloud."""
from __future__ import annotations
import json, logging, sqlite3, threading, time, uuid
from datetime import datetime, timezone


def now():
    return datetime.now(timezone.utc).isoformat()


class BackgroundJobQueue:
    def __init__(self, db_path, handler, max_attempts=3):
        self.db_path = str(db_path)
        self.handler = handler
        self.max_attempts = max_attempts
        self._stop = threading.Event()
        with sqlite3.connect(self.db_path) as db:
            db.execute("""CREATE TABLE IF NOT EXISTS jobs (
              id TEXT PRIMARY KEY, type TEXT NOT NULL, payload TEXT NOT NULL,
              status TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
              max_attempts INTEGER NOT NULL DEFAULT 3, created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL, run_after REAL NOT NULL DEFAULT 0,
              result TEXT, error TEXT)""")
            db.execute("CREATE INDEX IF NOT EXISTS idx_jobs_status_due ON jobs(status,run_after,created_at,id)")
            db.execute("CREATE INDEX IF NOT EXISTS idx_jobs_created_id ON jobs(created_at DESC,id DESC)")
            # Recover jobs interrupted by a process/device restart.
            db.execute("UPDATE jobs SET status='retrying',run_after=?,updated_at=? WHERE status='processing'",
              (time.time(), now()))
        self.thread = threading.Thread(target=self._run, daemon=True, name="am-model-cloud-job-worker")
        self.thread.start()

    def enqueue(self, job_type, payload):
        job_id = str(uuid.uuid4()); stamp = now()
        with sqlite3.connect(self.db_path) as db:
            db.execute("INSERT INTO jobs(id,type,payload,status,attempts,max_attempts,created_at,updated_at,run_after) VALUES(?,?,?,?,?,?,?,?,?)",
              (job_id, job_type, json.dumps(payload), "queued", 0, self.max_attempts, stamp, stamp, time.time()))
        return job_id

    @staticmethod
    def public(row):
        return {"id": row["id"], "type": row["type"], "status": row["status"],
          "attempts": row["attempts"], "maxAttempts": row["max_attempts"],
          "createdAt": row["created_at"], "updatedAt": row["updated_at"],
          "result": json.loads(row["result"]) if row["result"] else None, "error": row["error"] or ""}

    def get(self, job_id):
        with sqlite3.connect(self.db_path) as db:
            db.row_factory = sqlite3.Row
            row = db.execute("SELECT * FROM jobs WHERE id=?", (job_id,)).fetchone()
            return self.public(row) if row else None

    def recent(self, limit=26):
        with sqlite3.connect(self.db_path) as db:
            db.row_factory = sqlite3.Row
            return [self.public(row) for row in db.execute("SELECT * FROM jobs ORDER BY created_at DESC,id DESC LIMIT ?", (min(100,max(1,limit)),)).fetchall()]

    def retry(self, job_id):
        with sqlite3.connect(self.db_path) as db:
            changed = db.execute("UPDATE jobs SET status='queued',attempts=0,error=NULL,run_after=?,updated_at=? WHERE id=? AND status='failed'",
              (time.time(), now(), job_id)).rowcount
            return changed == 1

    def _run(self):
        logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
        while not self._stop.is_set():
            try:
                with sqlite3.connect(self.db_path) as db:
                    db.row_factory = sqlite3.Row
                    row = db.execute("SELECT * FROM jobs WHERE status IN ('queued','retrying') AND run_after<=? ORDER BY created_at,id LIMIT 1", (time.time(),)).fetchone()
                    if row:
                        job = dict(row)
                        db.execute("UPDATE jobs SET status='processing',attempts=attempts+1,updated_at=? WHERE id=?", (now(), job['id']))
                    else:
                        job = None
                if job is None:
                    self._stop.wait(0.5); continue
                try:
                    result = self.handler(job['type'], json.loads(job['payload']))
                    with sqlite3.connect(self.db_path) as db:
                        db.execute("UPDATE jobs SET status='completed',result=?,error=NULL,updated_at=? WHERE id=?", (json.dumps(result),now(),job['id']))
                    logging.info("job %s (%s) completed", job['id'], job['type'])
                except Exception as exc:
                    attempts = job['attempts'] + 1
                    status = 'retrying' if attempts < job['max_attempts'] else 'failed'
                    with sqlite3.connect(self.db_path) as db:
                        db.execute("UPDATE jobs SET status=?,error=?,run_after=?,updated_at=? WHERE id=?",
                          (status,str(exc)[:2000],time.time()+min(60,2**attempts),now(),job['id']))
                    logging.exception("job %s (%s) %s", job['id'], job['type'], status)
            except Exception:
                logging.exception("background job worker loop error")
                self._stop.wait(1)

    def stop(self):
        self._stop.set()
