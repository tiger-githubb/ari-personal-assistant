import collections
import fnmatch
import json
import re
from pathlib import Path

from . import transcripts
from .core import (
    IDENTIFIER,
    PRIVATE,
    SECRET,
    TRANSCRIPT_SOURCE,
    WEB,
    digest,
    slug,
    stamp,
)

SOURCES = ("chatgpt-web", "claude-web", "claude-code", "codex", TRANSCRIPT_SOURCE)
CANDIDATE = re.compile(
    r"\b(?:[ée]viter|adopt\w*|chois\w*|consign\w*|conserv\w*|corrig\w*|"
    r"d[ée]cid\w*|d[ée]cision\w*|d[ée]sormais|dor[ée]navant|envisag\w*|"
    r"favoris\w*|gard\w*|id[ée]e\w*|interdi\w*|jamais|m[ée]moris\w*|"
    r"obligatoir\w*|pr[ée]f[ée]r\w*|pr[ée]vu\w*|priorit\w*|propos\w*|"
    r"syst[ée]matiquement|toujours|valid\w*|accepte\w*|f[ai]is|utilis\w*|"
    r"accepted|agreed|always|choose|chosen|correct\w*|decision\w*|from now on|"
    r"idea|instead|keep|must|next step\w*|never|pending|plan|prefer\w*|"
    r"recommend\w*|requir\w*|should|suggest\w*|todo|use|we will|we use)\b|"
    r"\b(?:reste [àa]|il faut|[àa] faire|on part sur|on retient|plus tard|"
    r"je veux|je voudrais|c.est bon|ok pour|oui pour)\b",
    re.IGNORECASE,
)
WRAPPER = re.compile(
    r"^\s*(?:<environment_context>|<system-reminder>|<local-command-(?:"
    r"caveat|stdout|stderr)>|<command-name>|<skill>|<user_action>|"
    r"<task-notification>|<bash-(?:input|stdout|stderr)>|"
    r"This session is being continued from a previous conversation)",
    re.IGNORECASE,
)
CHAT_ROLES = {"user", "assistant"}
SHORT_APPROVAL = re.compile(
    r"^(?:je valide|je confirme|validé|approuvé|let.s do it|approved|go ahead)[.!\s]*$",
    re.IGNORECASE,
)


def matches(patterns, *values):
    return any(
        fnmatch.fnmatchcase(str(v).casefold(), p.casefold())
        for p in patterns
        for v in values
    )


def excluded(cfg, source, project="", conversation="", path="", title=""):
    rules = cfg["exclude"]
    return (
        matches(rules["sources"], source)
        or matches(rules["projects"], project, slug(project), path)
        or matches(
            rules["conversations"], conversation, f"{source}:{conversation}", title
        )
    )


def project_name(cfg, value):
    name = Path(value).name if value else "général"
    for group, aliases in cfg.get("project_aliases", {}).items():
        if matches(aliases, name, value):
            return group
    return slug(name) or "general"


def filepath_groups(cfg, source):
    for location in cfg["sources"][source]:
        directory = Path(location["path"]).expanduser()
        if not directory.is_dir():
            continue
        yield from (
            (file, location["format"], directory)
            for file in directory.glob(location["glob"])
            if file.is_file()
            and not file.is_symlink()
            and (
                source != TRANSCRIPT_SOURCE
                or (
                    file.suffix.lower() in transcripts.EXTENSIONS
                    and file.resolve().is_relative_to(directory.resolve())
                )
            )
        )


def link_for(source, cid, link=""):
    if source in WEB:
        host, route = (
            ("chatgpt.com", "c") if source == "chatgpt-web" else ("claude.ai", "chat")
        )
        if re.fullmatch(
            rf"https://{re.escape(host)}/(?:g/[A-Za-z0-9_-]+/)?{route}/[A-Za-z0-9_-]+",
            link,
        ):
            return link
        if re.fullmatch(r"[a-zA-Z0-9-]{12,80}", cid):
            return f"https://{host}/{route}/{cid}"
    if source == "codex" and re.fullmatch(r"[a-f0-9-]{36}", cid):
        return f"codex://threads/{cid}"
    return ""


def visible_text(content):
    if isinstance(content, str):
        return content
    if not isinstance(content, list):
        return ""
    return "\n".join(
        block["text"]
        for block in content
        if isinstance(block, dict)
        and block.get("type") in ("text", "input_text", "output_text")
        and isinstance(block.get("text"), str)
    )


def session_event(format_, event, context):
    kind = event.get("type")
    if format_ == "codex":
        payload = event.get("payload") or {}
        if kind == "session_meta":
            context.update(
                cid=payload.get("id") or payload.get("session_id"),
                project=payload.get("cwd") or "",
                date=payload.get("timestamp"),
            )
        if kind == "turn_context" and not context.get("project"):
            context["project"] = payload.get("cwd") or ""
        if kind != "response_item" or payload.get("type") != "message":
            return None
        if payload.get("phase") not in (None, "final_answer"):
            return None
        return (
            payload.get("id"),
            event.get("timestamp"),
            payload.get("role"),
            visible_text(payload.get("content")),
        )
    if event.get("isSidechain"):
        return None
    if event.get("sessionId"):
        context["cid"] = event["sessionId"]
    if event.get("cwd"):
        context["project"] = event["cwd"]
    if kind == "custom-title":
        context["title"] = event.get("customTitle") or ""
    if kind not in CHAT_ROLES or event.get("isMeta") or event.get("isCompactSummary"):
        return None
    return (
        event.get("uuid"),
        event.get("timestamp"),
        kind,
        visible_text((event.get("message") or {}).get("content")),
    )


def insert_message(db, cfg, source, context, record):
    mid, raw_date, role, body = record
    cid = str(context.get("cid") or "")
    roles = {"participant"} if source == TRANSCRIPT_SOURCE else CHAT_ROLES
    if not IDENTIFIER.fullmatch(cid) or role not in roles:
        return False
    date = stamp(raw_date) or stamp(context.get("date"))
    if not date or not body.strip() or WRAPPER.match(body):
        return False
    project = project_name(cfg, context.get("project"))
    if excluded(
        cfg, source, project, cid, context.get("project", ""), context.get("title", "")
    ):
        return False
    mid = str(mid or digest(f"{date}:{role}:{body}")[:32])
    if not IDENTIFIER.fullmatch(mid):
        mid = digest(mid)[:32]
    revision = digest(body)
    cursor = db.execute(
        """INSERT OR IGNORE INTO messages(source,conversation,mid,date,role,project,link,body,revision)
           VALUES (?,?,?,?,?,?,?,?,?)""",
        (
            source,
            cid,
            mid,
            date,
            role,
            project,
            link_for(source, cid, context.get("link", "")),
            body,
            revision,
        ),
    )
    if cursor.rowcount == 0:
        return False
    if PRIVATE.search(body) or SECRET.search(body):
        return True
    for part, offset in enumerate(range(0, len(body), 2400)):
        excerpt = body[offset : offset + 2600].strip()
        if (
            source == TRANSCRIPT_SOURCE
            or CANDIDATE.search(excerpt)
            or any(name in excerpt.casefold() for name in cfg.get("project_aliases", {}))
            or (role == "user" and SHORT_APPROVAL.fullmatch(excerpt))
        ):
            db.execute(
                "INSERT INTO jobs(seq,part,excerpt) VALUES (?,?,?)",
                (cursor.lastrowid, part, excerpt),
            )
    return True


def prefetched_context(path, format_):
    """Read only metadata so an initial exclusion can apply to every record."""
    context = {"cid": path.stem}
    with path.open("rb") as stream:
        for index, raw in enumerate(stream):
            if index == 160:
                break
            if len(raw) > 2_000_000:
                continue
            try:
                event = json.loads(raw)
            except (UnicodeError, ValueError):
                continue
            session_event(format_, event, context)
            if format_ == "codex" and context.get("project"):
                break
    return context


def signature_at(stream, offset):
    stream.seek(max(0, offset - 4096))
    return digest(stream.read(min(offset, 4096)))


def local_file(db, cfg, source, path, format_):
    saved = db.execute(
        "SELECT * FROM files WHERE source=? AND path=?", (source, str(path))
    ).fetchone()
    current = path.stat()
    signature = (
        f"{current.st_dev}:{current.st_ino}:{current.st_size}:{current.st_mtime_ns}"
    )
    if saved and saved["signature"].split("/", 1)[0] == signature:
        return 0, 0
    context = prefetched_context(path, format_)
    project = project_name(cfg, context.get("project"))
    if excluded(
        cfg,
        source,
        project,
        context.get("cid", ""),
        context.get("project", ""),
        context.get("title", ""),
    ):
        return 0, 0
    offset = inserted = invalid = 0
    with path.open("rb") as stream:
        if saved and saved["offset"] <= current.st_size:
            old_signature, _, tail = saved["signature"].partition("/")
            if old_signature.split(":")[:2] == signature.split(":")[:2] and (
                signature_at(stream, saved["offset"]) == tail
            ):
                offset = saved["offset"]
                context = json.loads(saved["context"]) | context
        stream.seek(offset)
        # Cap this read at the file size observed before opening it.
        while stream.tell() < current.st_size:
            raw = stream.readline(current.st_size - stream.tell())
            if not raw.endswith(b"\n"):
                break
            offset = stream.tell()
            try:
                event = json.loads(raw)
                record = session_event(format_, event, context)
                if record:
                    inserted += insert_message(db, cfg, source, context, record)
            except (ValueError, AttributeError, UnicodeError, TypeError):
                invalid += 1
        tail = signature_at(stream, offset)
    db.execute(
        "INSERT OR REPLACE INTO files VALUES (?,?,?,?,?)",
        (source, str(path), f"{signature}/{tail}", offset, json.dumps(context)),
    )
    return inserted, invalid


def export_rows(path, source, directory=None):
    data = json.loads(path.read_bytes())
    for chat in data if isinstance(data, list) else [data]:
        cid = chat.get("conversation_id") or chat.get("id") or chat.get("uuid")
        relative = path.relative_to(directory).parts[:-1] if directory else ()
        project = next(
            (part for part in relative if part not in ("Archived", "Recent")), ""
        )
        provider_project = (
            chat.get("project_id") or chat.get("project_uuid") or chat.get("gizmo_id")
        )
        context = {
            "cid": cid,
            "project": chat.get("project") or project or provider_project or "",
            "provider_project": provider_project or "",
            "date": chat.get("create_time") or chat.get("created_at"),
            "title": chat.get("title") or chat.get("name") or "",
        }
        if source == "chatgpt-web":
            mapping = chat.get("mapping", {})
            if not isinstance(mapping, dict) or not isinstance(
                chat.get("messages", []), list
            ):
                raise ValueError("Unrecognized ChatGPT export")
            node_id = chat.get("current_node")
            chain, seen = [], set()
            while node_id in mapping and node_id not in seen:
                seen.add(node_id)
                node = mapping[node_id]
                chain.append(node)
                node_id = node.get("parent")
            nodes = reversed(chain) if chain else mapping.values()
            messages = chat.get("messages") or (
                node.get("message") or {} for node in nodes
            )
            for msg in messages:
                if (msg.get("metadata") or {}).get(
                    "is_visually_hidden_from_conversation"
                ):
                    continue
                parts = msg.get("content") or {}
                content = "\n".join(
                    p for p in parts.get("parts", []) if isinstance(p, str)
                ) or (parts.get("text") or "")
                yield (
                    context,
                    (
                        msg.get("id"),
                        msg.get("create_time"),
                        (msg.get("author") or {}).get("role"),
                        content,
                    ),
                )
        elif source == "claude-web":
            for msg in chat.get("chat_messages", []):
                text = msg.get("text") or visible_text(msg.get("content"))
                role = "user" if msg.get("sender") == "human" else msg.get("sender")
                yield context, (msg.get("uuid"), msg.get("created_at"), role, text)


def web_file(db, cfg, source, path, format_, directory):
    current = path.stat()
    signature = (
        f"{current.st_dev}:{current.st_ino}:{current.st_size}:{current.st_mtime_ns}"
    )
    saved = db.execute(
        "SELECT signature FROM files WHERE source=? AND path=?", (source, str(path))
    ).fetchone()
    if saved and saved[0] == signature:
        return 0, 0
    records = export_rows(path, source, directory if format_ == "bridge" else None)
    inserted = sum(
        insert_message(db, cfg, source, context, record) for context, record in records
    )
    db.execute(
        "INSERT OR REPLACE INTO files VALUES (?,?,?,0,'{}')",
        (source, str(path), signature),
    )
    return inserted, 0


def transcript_file(db, cfg, path, directory):
    current = path.stat()
    signature = (
        f"{current.st_dev}:{current.st_ino}:{current.st_size}:{current.st_mtime_ns}"
    )
    saved = db.execute(
        "SELECT signature,context FROM files WHERE source=? AND path=?",
        (TRANSCRIPT_SOURCE, str(path)),
    ).fetchone()
    if saved and saved["signature"] == signature:
        return 0, 0
    document = transcripts.read_document(path, directory, current)
    if document is None:
        return 0, 0
    text, meta, segments = document
    fingerprint = digest(text)
    duplicate = db.execute(
        "SELECT id FROM transcripts WHERE fingerprint=? LIMIT 1", (fingerprint,)
    ).fetchone()
    previous = json.loads(saved["context"]).get("cid") if saved else None
    explicit = f"echange-{digest(meta['id'])[:20]}" if meta["id"] else None
    cid = (
        previous
        or explicit
        or (duplicate["id"] if duplicate else f"echange-{fingerprint[:20]}")
    )
    project = slug(project_name(cfg, meta["project"])) or "general"
    if excluded(
        cfg, TRANSCRIPT_SOURCE, project, cid, str(path), meta["title"]
    ) or excluded(cfg, TRANSCRIPT_SOURCE, project, path.name, str(path), meta["id"]):
        return 0, 0

    old = db.execute("SELECT metadata FROM transcripts WHERE id=?", (cid,)).fetchone()
    if old:
        older = json.loads(old["metadata"])
        if meta["date_origin"] == older["date_origin"] == "date du fichier":
            meta["date"] = older["date"]
        if duplicate and older.get("path") and Path(older["path"]).is_file():
            meta = older
    if meta.get("path") is None:
        meta.update(path=str(path), project=project)
    db.execute(
        """INSERT INTO transcripts VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET
               fingerprint=excluded.fingerprint, metadata=excluded.metadata""",
        (cid, fingerprint, json.dumps(meta, ensure_ascii=False)),
    )
    ctx = {"cid": cid, "title": meta["title"], "project": meta["project"]}
    added = sum(
        insert_message(
            db,
            cfg,
            TRANSCRIPT_SOURCE,
            ctx,
            (
                segment.key,
                f"{meta['date']}T00:00:00+00:00",
                "participant",
                segment.body,
            ),
        )
        for segment in segments
    )
    db.execute(
        "INSERT OR REPLACE INTO files VALUES (?,?,?,0,?)",
        (TRANSCRIPT_SOURCE, str(path), signature, json.dumps({"cid": cid})),
    )
    return added, 0


def scan(db, cfg, sources):
    result = {}
    for source in sources:
        counts = collections.Counter(
            fichiers=0, messages=0, erreurs=0, lignes_invalides=0
        )
        result[source] = counts
        if excluded(cfg, source):
            counts["état"] = "exclue"
            continue
        try:
            files = list(filepath_groups(cfg, source))
            counts["état"] = "accessible" if files else "aucun flux local"
            for path, format_, directory in files:
                counts["fichiers"] += 1
                try:
                    with db:
                        if format_ in ("codex", "claude-code"):
                            added, invalid = local_file(db, cfg, source, path, format_)
                        elif format_ == TRANSCRIPT_SOURCE:
                            added, invalid = transcript_file(db, cfg, path, directory)
                        else:
                            added, invalid = web_file(
                                db, cfg, source, path, format_, directory
                            )
                    counts["messages"] += added
                    counts["lignes_invalides"] += invalid
                except (OSError, ValueError, AttributeError, TypeError, KeyError):
                    counts["erreurs"] += 1
        except OSError:
            counts.update(état="accès refusé")
    return result
