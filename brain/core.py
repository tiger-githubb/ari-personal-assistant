import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import sqlite3
import tempfile
import unicodedata
from pathlib import Path

ROOT = Path.home() / "Library/Application Support/The Brain"
LABEL = "com.aristide.the-brain"
BACKFILL_REQUEST = "catch-up.local"
LOCAL_SOURCES = ("claude-code", "codex")
TRANSCRIPT_SOURCE = "transcriptions"
WEB = {"chatgpt-web": "ChatGPT", "claude-web": "Claude"}
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}")
IDENTIFIER = re.compile(r"[A-Za-z\d_.:-]{1,160}\Z")
SECRET = re.compile(
    r"-----BEGIN [^-\n]*PRIVATE KEY-----|\b(?:sk-(?:ant-)?|gh[pousr]_|github_pat_|"
    r"xox[baprs]-|AKIA|AIza|sb_(?:secret|publishable)_|eyJ)[a-zA-Z\d_.-]{12,}"
    r"|\b(?:authorization\s*:\s*bearer\s+|(?:password|passwd|mot de passe|"
    r"session[_-]?token|client[_-]?secret|api[_-]?key|access[_-]?token|"
    r"refresh[_-]?token)\s*[:=]\s*[\x22\x27]?)[^\s\x22\x27<>]{8,}"
    r"|\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"
    r"|(?:\b\d[ -]?){13,19}\b",
    re.IGNORECASE,
)
PRIVATE = re.compile(
    r"\b(?:medical (?:record|history)|dossier m[ée]dical|num[ée]ro de passeport|"
    r"seed phrase|code de r[ée]cup[ée]ration|NE PAS M[ÉE]MORISER|DO NOT REMEMBER)\b",
    re.IGNORECASE,
)

SCHEMA = """
CREATE TABLE IF NOT EXISTS files (
 source TEXT, path TEXT, signature TEXT, offset INTEGER, context TEXT,
 PRIMARY KEY(source,path)
);
CREATE TABLE IF NOT EXISTS messages (
 seq INTEGER PRIMARY KEY, source TEXT, conversation TEXT, mid TEXT,
 date TEXT, role TEXT, project TEXT, link TEXT, body TEXT, revision TEXT,
 UNIQUE(source,conversation,mid,revision)
);
CREATE INDEX IF NOT EXISTS conversation_messages ON messages(source,conversation,seq);
CREATE TABLE IF NOT EXISTS jobs (
 id INTEGER PRIMARY KEY, seq INTEGER REFERENCES messages(seq), part INTEGER,
 excerpt TEXT, done INTEGER DEFAULT 0, failures INTEGER DEFAULT 0,
 UNIQUE(seq,part)
);
CREATE INDEX IF NOT EXISTS jobs_pending ON jobs(done,failures,id);
CREATE TABLE IF NOT EXISTS cards (
 id TEXT PRIMARY KEY, project TEXT, topic TEXT, kind TEXT,
 published TEXT DEFAULT '', target TEXT DEFAULT ''
);
CREATE TABLE IF NOT EXISTS facts (
 card TEXT REFERENCES cards(id), job INTEGER REFERENCES jobs(id),
 status TEXT, summary TEXT, correction INTEGER,
 PRIMARY KEY(card,job,summary)
);
CREATE TABLE IF NOT EXISTS suppressed_facts (
 card TEXT, job INTEGER, summary TEXT, batch TEXT, reason TEXT, retained TEXT,
 PRIMARY KEY(card,job,summary)
);
CREATE VIEW IF NOT EXISTS active_facts AS
 SELECT f.* FROM facts f WHERE NOT EXISTS (
   SELECT 1 FROM suppressed_facts s
   WHERE s.card=f.card AND s.job=f.job AND s.summary=f.summary
 );
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS transcripts (
 id TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, metadata TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS transcripts_fingerprint ON transcripts(fingerprint);
"""


def now():
    return dt.datetime.now(dt.UTC).isoformat(timespec="seconds")


def stamp(value):
    try:
        if isinstance(value, (int, float)):
            if value > 1e11:
                value /= 1000
            return dt.datetime.fromtimestamp(value, dt.UTC).isoformat()
        parsed = dt.datetime.fromisoformat(value)
        return parsed.astimezone(dt.UTC).isoformat()
    except (TypeError, ValueError, OverflowError, OSError):
        return ""


def digest(value):
    if isinstance(value, str):
        value = value.encode()
    return hashlib.sha256(value).hexdigest()


def source_reference(row):
    return digest(
        f"{row['source']}:{row['conversation']}:{row['mid']}:{row['revision']}"
    )[:12]


def slug(value):
    ascii_text = (
        unicodedata.normalize("NFKD", str(value)).encode("ascii", "ignore").decode()
    )
    return re.sub(r"[^a-z0-9]+", "-", ascii_text.lower()).strip("-")[:90]


def safe_text(value, length):
    if not isinstance(value, str) or SECRET.search(value) or PRIVATE.search(value):
        return ""
    return " ".join(value.split())[:length].strip()


def atomic(path, data, mode=0o600, expected=None, full_sync=True):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if isinstance(data, str):
        data = data.encode()
    with tempfile.NamedTemporaryFile(
        dir=path.parent, prefix=".brain-", delete=False
    ) as tmp:
        scratch = Path(tmp.name)
        try:
            os.fchmod(tmp.fileno(), mode)
            tmp.write(data)
            tmp.flush()
            os.fsync(tmp.fileno())
            if full_sync and hasattr(fcntl, "F_FULLFSYNC"):
                fcntl.fcntl(tmp.fileno(), fcntl.F_FULLFSYNC)
            if expected is not None and file_digest(path) != expected:
                return False
            os.replace(scratch, path)
            dirfd = os.open(path.parent, os.O_RDONLY)
            try:
                os.fsync(dirfd)
            finally:
                os.close(dirfd)
        finally:
            scratch.unlink(missing_ok=True)
    return True


def file_digest(path):
    try:
        if path.is_symlink():
            return "symlink"
        return digest(path.read_bytes())
    except FileNotFoundError:
        return ""


def config(root=ROOT):
    cfg = json.loads((root / "config.json").read_text())
    cfg["sources"].setdefault(TRANSCRIPT_SOURCE, transcript_locations(root))
    return cfg


def transcript_locations(root):
    return [
        {
            "path": str(root / "Transcriptions à traiter"),
            "format": TRANSCRIPT_SOURCE,
            "glob": "**/*",
        }
    ]


def connect(root=ROOT, simulation=False, readonly=False):
    path = root / "archive.sqlite"
    if simulation:
        db = sqlite3.connect(":memory:")
        if path.exists():
            with contextlib.closing(
                sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
            ) as source:
                source.backup(db)
    elif readonly:
        db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
    else:
        db = sqlite3.connect(path)
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("PRAGMA synchronous=FULL")
        db.execute("PRAGMA fullfsync=ON")
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys=ON")
    if not readonly:
        db.executescript(SCHEMA)
    return db


@contextlib.contextmanager
def lock(root):
    with (root / "pipeline.lock").open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def setting(db, key, default=""):
    row = db.execute("SELECT value FROM settings WHERE key=?", (key,)).fetchone()
    return row[0] if row else default


def set_setting(db, key, value):
    db.execute("INSERT OR REPLACE INTO settings VALUES (?,?)", (key, str(value)))
