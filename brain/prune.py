"""Apply a reviewed, reversible batch of exclusions from generated memory."""

import json
import os
from pathlib import Path

from .core import digest, file_digest, source_reference
from .dossiers import SLUG

REASONS = {"doublon", "tautologie", "statut intermédiaire", "hors sujet"}


def reviewed_rows(db, cfg, plan):
    project = plan["project"]
    batch = plan["batch"]
    if not SLUG.fullmatch(project) or not SLUG.fullmatch(batch):
        raise ValueError("identifiant de projet ou de lot invalide")
    vault = Path(cfg["vault"])
    reviewed, conflicts = [], set()
    planned_cards = {item["fiche"] for item in plan["entries"]}
    for item in plan["entries"]:
        cid = item["fiche"]
        keep = item.get("conserver", "")
        reason = item["raison"]
        if (
            not SLUG.fullmatch(cid)
            or reason not in REASONS
            or (keep and (not SLUG.fullmatch(keep) or keep in planned_cards))
        ):
            raise ValueError("fiche, raison ou cible invalide")
        card = db.execute(
            "SELECT project,published FROM cards WHERE id=?", (cid,)
        ).fetchone()
        if not card or card["project"] != project:
            raise ValueError("fiche de purge hors projet")
        if (
            keep
            and not db.execute(
                """SELECT 1 FROM cards c JOIN active_facts f ON f.card=c.id
               WHERE c.id=? AND c.project=?""",
                (keep, project),
            ).fetchone()
        ):
            raise ValueError("fiche à conserver absente")
        current = file_digest(vault / "Fiches" / f"{cid}.md")
        if current and current != card["published"]:
            conflicts.add(cid)
            continue
        candidates = db.execute(
            """SELECT f.*,m.source,m.conversation,m.mid,m.revision
               FROM facts f JOIN jobs j ON j.id=f.job JOIN messages m ON m.seq=j.seq
               WHERE f.card=? AND f.job=?""",
            (cid, item["job"]),
        )
        row = next(
            (
                row
                for row in candidates
                if digest(row["summary"]) == item["empreinte"]
                and source_reference(row) == item["source"]
            ),
            None,
        )
        if row is None:
            raise ValueError("le fait à retirer ne correspond plus au relevé")
        reviewed.append((cid, row["job"], row["summary"], batch, reason, keep))
    return batch, reviewed, sorted(conflicts)


def apply(db, cfg, path):
    plan = json.loads(path.read_text())
    batch, rows, conflicts = reviewed_rows(db, cfg, plan)
    before = db.total_changes
    with db:
        db.executemany(
            "INSERT OR IGNORE INTO suppressed_facts VALUES (?,?,?,?,?,?)", rows
        )
    return {
        "lot": batch,
        "faits_retirés": db.total_changes - before,
        "conflits": conflicts,
    }


def restore(db, batch):
    if not SLUG.fullmatch(batch):
        raise ValueError("identifiant de lot invalide")
    with db:
        restored = db.execute("DELETE FROM suppressed_facts WHERE batch=?", (batch,))
    return {"lot": batch, "faits_rétablis": restored.rowcount, "conflits": []}


def sync_directory(path):
    handle = os.open(path, os.O_RDONLY)
    try:
        os.fsync(handle)
    finally:
        os.close(handle)


def archive(root, path, current, published):
    if not published:
        return not current
    backup = root / "archives-fiches" / path.stem / f"{published}.md"
    if not current:
        return file_digest(backup) == published
    if current != published or file_digest(backup) not in ("", published):
        return False
    backup.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if file_digest(path) != current:
        return False
    path.replace(backup)
    sync_directory(backup.parent)
    sync_directory(path.parent)
    return True
