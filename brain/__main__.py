import argparse
import contextlib
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

from . import consolidate, context, prune, sources, transcripts, vault
from .core import (
    BACKFILL_REQUEST,
    LABEL,
    LOCAL_SOURCES,
    ROOT,
    TRANSCRIPT_SOURCE,
    atomic,
    config,
    connect,
    lock,
    now,
    safe_text,
    set_setting,
    setting,
    slug,
)


def as_json(result):
    print(json.dumps(result, ensure_ascii=False, indent=2))


def due(cfg):
    local = dt.datetime.now().astimezone()
    hour, minute = map(int, cfg["schedule"].split(":"))
    latest = local.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if local < latest:
        latest -= dt.timedelta(days=1)
    return latest.date().isoformat()


def status(db, cfg, root):
    stats = {}
    for source in sources.SOURCES:
        messages, conversations, latest = db.execute(
            "SELECT COUNT(*),COUNT(DISTINCT conversation),MAX(date) FROM messages WHERE source=?",
            (source,),
        ).fetchone()
        pending, done = db.execute(
            """SELECT COUNT(*) FILTER (WHERE j.done=0), COUNT(*) FILTER (WHERE j.done=1)
               FROM jobs j JOIN messages m ON m.seq=j.seq WHERE m.source=?""",
            (source,),
        ).fetchone()
        stats[source] = {
            "messages": messages,
            "conversations": conversations,
            "dernière_date": latest,
            "en_attente": pending,
            "analysés": done,
            "collecte": json.loads(setting(db, f"collect:{source}", "{}")),
        }
    return {
        "sources": stats,
        "coffre": cfg["vault"],
        "horaire": cfg["schedule"],
        "dernière_nuit": setting(db, "nightly"),
        "fiches": db.execute(
            "SELECT COUNT(DISTINCT card) FROM active_facts"
        ).fetchone()[0],
        "transcriptions": {
            "dépôts": [loc["path"] for loc in cfg["sources"][TRANSCRIPT_SOURCE]],
            "échanges": db.execute("SELECT COUNT(*) FROM transcripts").fetchone()[0],
        },
        "rattrapage_local": (root / BACKFILL_REQUEST).exists(),
        "rapport": str(root / "reports" / "latest.json"),
    }


def diagnostics(root, cfg):
    try:
        present = any(
            m.get("name") == cfg["model"]
            for m in consolidate.local_request("/api/tags", timeout=3).get("models", [])
        )
    except (OSError, ValueError, AttributeError):
        present = False
    try:
        qmd_ok = vault.qmd(root, cfg, ["--version"], timeout=8).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        qmd_ok = False
    loaded = (
        subprocess.run(
            ["/bin/launchctl", "print", f"gui/{os.getuid()}/{LABEL}"],
            capture_output=True,
            check=False,
        ).returncode
        == 0
    )
    return {
        "coffre": cfg["vault"],
        "données_privées": str(root),
        "horaire_local": cfg["schedule"],
        "launchd": loaded,
        "modèle_local": cfg["model"] if present else "indisponible",
        "qmd": qmd_ok,
        "git": vault.Git(Path(cfg["vault"])).head(),
    }


def save_report(root, report):
    payload = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    directory = root / "reports"
    atomic(directory / "latest.json", payload)
    atomic(
        directory / f"{report['heure'].replace(':', '-')}-{os.getpid()}.json", payload
    )
    archived = sorted(directory.glob("2*.json"), reverse=True)
    for item in archived[120:]:
        item.unlink()


def recover_model_if_needed():
    from .install import MODEL_LABEL, launchctl

    try:
        consolidate.local_request("/api/version", timeout=8)
        return "joignable"
    except (OSError, ValueError):
        result = launchctl(
            "kickstart", "-k", f"gui/{os.getuid()}/{MODEL_LABEL}", check=False
        )
        if result.returncode:
            return "service non joignable"
    for _ in range(8):
        try:
            consolidate.local_request("/api/version", timeout=3)
            return "redémarré"
        except (OSError, ValueError):
            time.sleep(1)
    return "service non joignable après relance"


def claude_context(root, cfg):
    prompt = safe_text(json.load(sys.stdin).get("prompt"), 650)
    if not prompt:
        return
    tokens = consolidate.words(prompt)
    with contextlib.closing(connect(root, readonly=True)) as db:
        projects = {
            row[0]
            for row in db.execute(
                "SELECT DISTINCT project FROM cards WHERE project!='general'"
            )
            if consolidate.words(row[0]) and consolidate.words(row[0]) <= tokens
        }
    past = re.search(
        r"\b(?:décision|préférence|convenu|choisi|précédem\w+|on avait|we decided|previously|"
        r"réunion|client|appel|événement|engagement|meeting|follow-up)\b",
        prompt,
        re.IGNORECASE,
    )
    if (
        not projects
        and not past
        and not any(vault.project_candidates(root, root / "search", prompt))
    ):
        return
    with contextlib.closing(connect(root, readonly=True)) as db:
        packet = context.collect(root, cfg, db, prompt, limit=5, text_only=True)
    additional = context.hook_text(packet)
    if additional:
        as_json(
            {
                "hookSpecificOutput": {
                    "hookEventName": "UserPromptSubmit",
                    "additionalContext": additional,
                }
            }
        )


def work(args, root, cfg, db):
    request = root / BACKFILL_REQUEST
    backfill = (
        args.command == "run"
        and args.scheduled
        and not args.dry_run
        and request.is_file()
    )
    selected = LOCAL_SOURCES if backfill else args.source or sources.SOURCES
    budget = args.budget or cfg["budget"]
    if backfill:
        budget = min(budget, 100)
    report = {"heure": now(), "mode": args.command, "simulation": args.dry_run}
    if args.command in ("import", "run"):
        report["collecte"] = sources.scan(db, cfg, selected)
        if not args.dry_run:
            with db:
                for source, result in report["collecte"].items():
                    set_setting(
                        db,
                        f"collect:{source}",
                        json.dumps(dict(result), ensure_ascii=False),
                    )
    if args.command == "import":
        if args.dry_run:
            report["dossiers"] = {source: cfg["sources"][source] for source in selected}
            report["exclusions"] = cfg["exclude"]
        else:
            save_report(root, report)
        as_json(report)
        return 0
    if args.scheduled and not args.dry_run and root == ROOT:
        report["service_modèle"] = recover_model_if_needed()
    report["analyse"], _ = consolidate.run(
        db,
        cfg,
        selected,
        budget,
        slug(args.project) if args.project else None,
        args.limit,
        args.match,
        args.role,
    )
    report["publication"] = vault.publish(db, cfg, root, simulate=args.dry_run)
    if args.dry_run:
        as_json(report)
        return 0
    report["index_qmd"] = vault.update_qmd(root, cfg)
    scheduled_date = due(cfg)
    if (
        (args.scheduled or args.triggered)
        and not report["analyse"]["erreurs"]
        and (not setting(db, "nightly") or scheduled_date > setting(db, "nightly"))
    ):
        report["rattrapage_nuit"] = scheduled_date
        with db:
            set_setting(db, "nightly", scheduled_date)
    if backfill:
        remaining = db.execute(
            """SELECT COUNT(*) FROM jobs j JOIN messages m ON m.seq=j.seq
               WHERE j.done=0 AND m.source IN (?, ?)""",
            LOCAL_SOURCES,
        ).fetchone()[0]
        report["rattrapage_local"] = {"passages_en_attente": remaining}
        completed = not remaining and all(
            not result["erreurs"] and result["état"] != "accès refusé"
            for result in report["collecte"].values()
        )
    save_report(root, report)
    if backfill and completed:
        request.unlink(missing_ok=True)
    if args.scheduled or args.triggered:
        as_json(
            {
                "heure": report["heure"],
                "collecte": report.get("collecte", {}),
                "traités": report["analyse"]["traités"],
                "erreurs": report["analyse"]["erreurs"],
                "fiches": len(report["publication"]["fiches_modifiées"]),
                "échanges": report["publication"]["échanges_modifiés"],
                "index_qmd": report["index_qmd"],
                "rattrapage_local": report.get("rattrapage_local"),
                "rapport": str(root / "reports" / "latest.json"),
            }
        )
    else:
        as_json(report)
    return 0


def parser():
    cli = argparse.ArgumentParser(description="Mémoire secondaire locale")
    cli.add_argument("--state", type=Path, default=ROOT, help=argparse.SUPPRESS)
    commands = cli.add_subparsers(dest="command", required=True)
    commands.add_parser("doctor", help="diagnostiquer l’installation")
    commands.add_parser("status", help="consulter la progression par source")
    commands.add_parser(
        "catch-up", help="rattraper immédiatement tout l’historique local"
    )
    commands.add_parser(
        "publish", help="publier et indexer les dossiers locaux sans relancer l’analyse"
    ).add_argument("--dry-run", action="store_true")
    purge = commands.add_parser(
        "purge", help="archiver ou rétablir un lot de faits relus"
    )
    operation = purge.add_mutually_exclusive_group(required=True)
    operation.add_argument("--plan", type=Path)
    operation.add_argument("--restore", metavar="LOT")
    purge.add_argument("--dry-run", action="store_true")
    codex = commands.add_parser(
        "codex-backfill",
        help="consolider une tranche bornée avec le Codex Luna authentifié",
    )
    codex.add_argument(
        "--source",
        choices=LOCAL_SOURCES,
        action="append",
        help="source locale à traiter (défaut: Claude Code puis Codex)",
    )
    codex.add_argument(
        "--role",
        choices=("user", "assistant", "all"),
        default="user",
        help="rôle du passage à consolider (défaut: user)",
    )
    codex.add_argument(
        "--budget",
        type=int,
        choices=range(30, 18001),
        default=18000,
        metavar="SECONDES",
        help="durée maximale, entre 30 secondes et 5 heures",
    )
    codex.add_argument(
        "--limit",
        type=int,
        choices=range(1, 10001),
        default=633,
        metavar="PASSAGES",
        help="plafond de passages (défaut: 633)",
    )
    codex.add_argument(
        "--batches",
        type=int,
        choices=range(1, 10001),
        default=10000,
        metavar="LOTS",
        help="plafond de lots, utile au pilotage (défaut: 10000)",
    )
    commands.add_parser("_claude_context", help=argparse.SUPPRESS)
    for name in ("import", "process", "run"):
        cmd = commands.add_parser(name)
        cmd.add_argument("--dry-run", action="store_true")
        cmd.add_argument("--source", choices=sources.SOURCES, action="append")
        cmd.add_argument("--project")
        cmd.add_argument("--match", help="limiter l’analyse à un terme")
        cmd.add_argument("--role", choices=("user", "assistant"))
        cmd.add_argument("--limit", type=int, choices=range(1, 501), metavar="N")
        cmd.add_argument(
            "--budget", type=int, choices=range(5, 3601), metavar="SECONDES"
        )
        cmd.add_argument("--scheduled", action="store_true", help=argparse.SUPPRESS)
        cmd.add_argument("--triggered", action="store_true", help=argparse.SUPPRESS)
    cmd = commands.add_parser("search", help="rechercher une fiche sourcée")
    cmd.add_argument(
        "--text", action="store_true", help="utiliser la recherche textuelle"
    )
    cmd.add_argument("--limit", type=int, choices=range(1, 21), default=5)
    cmd.add_argument("query", nargs="+")
    cmd = commands.add_parser(
        "context", help="rassembler des passages sourcés pour répondre"
    )
    cmd.add_argument(
        "--text", action="store_true", help="utiliser la recherche textuelle"
    )
    cmd.add_argument("--limit", type=int, choices=range(1, 9), default=6)
    cmd.add_argument("--jusqu-au", type=dt.date.fromisoformat, metavar="AAA-MM-JJ")
    cmd.add_argument("query", nargs="+")
    commands.add_parser("projects", help="lister les projets connus")
    commands.add_parser("read", help="lire une fiche sourcée").add_argument("id")
    commands.add_parser(
        "source", help="résoudre une référence sans lire la transcription"
    ).add_argument("ref")
    commands.add_parser("schedule", help="modifier l’heure locale").add_argument(
        "hour", metavar="HH:MM"
    )
    return cli


def main():
    os.umask(0o077)
    args = parser().parse_args()
    root = args.state
    cfg = config(root)
    if args.command == "doctor":
        as_json(diagnostics(root, cfg))
    elif args.command == "_claude_context":
        claude_context(root, cfg)
    elif args.command == "catch-up":
        from .install import launchctl

        atomic(root / BACKFILL_REQUEST, now() + "\n")
        launchctl("kickstart", f"gui/{os.getuid()}/{LABEL}")
        as_json({"rattrapage_local": "demandé"})
    elif args.command == "codex-backfill":
        selected_sources = tuple(args.source or LOCAL_SOURCES)
        try:
            with lock(root), contextlib.closing(connect(root)) as db:
                imported = sources.scan(db, cfg, selected_sources)
                with db:
                    for source, result in imported.items():
                        set_setting(
                            db,
                            f"collect:{source}",
                            json.dumps(dict(result), ensure_ascii=False),
                        )
                from . import codex_worker

                totals, _changed, stop, model_ms = codex_worker.run(
                    db,
                    root,
                    cfg,
                    args.budget,
                    args.limit,
                    selected_sources,
                    args.role,
                    args.batches,
                )
                as_json(
                    {
                        "mode": "codex-backfill",
                        "modèle": codex_worker.MODEL,
                        "niveau": "medium",
                        "vitesse": "standard",
                        "sources": list(selected_sources),
                        "rôle": args.role,
                        "traités": totals["traités"],
                        "fiches": totals["fiches"],
                        "écartés": totals["écartés"],
                        "erreurs": totals["erreurs"],
                        "durée_modèle_ms": model_ms,
                        "arrêt": stop,
                        "rapport": str(root / "reports" / "codex-backfill.latest.json"),
                    }
                )
        except BlockingIOError:
            as_json({"état": "un autre traitement détient le verrou"})
            return 75
    elif args.command == "schedule":
        from .install import schedule

        schedule(root, cfg, args.hour)
    elif args.command in ("publish", "purge"):
        try:
            with (
                lock(root),
                contextlib.closing(connect(root, simulation=args.dry_run)) as db,
            ):
                result = {"simulation": args.dry_run}
                if args.command == "purge":
                    operation = (
                        prune.apply(db, cfg, args.plan)
                        if args.plan
                        else prune.restore(db, args.restore)
                    )
                    result["purge"] = operation
                publication = vault.publish(db, cfg, root, simulate=args.dry_run)
                result["publication"] = publication
                if not args.dry_run:
                    result["index_qmd"] = vault.update_qmd(root, cfg)
                    if args.command == "purge":
                        action = "retablissement" if args.restore else "purge"
                        atomic(
                            root / "reports" / f"{action}-{operation['lot']}.json",
                            json.dumps(result, ensure_ascii=False, indent=2) + "\n",
                        )
                as_json(result)
                errors = publication["erreurs_dossiers"] or any(
                    "erreur" in report or "erreur" in report.get("suivi", {})
                    for report in publication["projets"].values()
                )
                return int(bool(errors) or result.get("index_qmd") is False)
        except BlockingIOError:
            as_json({"état": "un traitement détient déjà le verrou"})
            return 75
        except (OSError, KeyError, TypeError, ValueError) as exc:
            as_json({"erreur": safe_text(str(exc), 140) or type(exc).__name__})
            return 2
    elif args.command == "search":
        engine, results = vault.search(
            root, cfg, " ".join(args.query), args.limit, args.text
        )
        as_json({"moteur": engine, "résultats": results})
    elif args.command == "context":
        with contextlib.closing(connect(root, readonly=True)) as db:
            as_json(
                context.collect(
                    root,
                    cfg,
                    db,
                    " ".join(args.query),
                    args.limit,
                    args.jusqu_au,
                    args.text,
                )
            )
    elif args.command == "projects":
        from . import projects

        with contextlib.closing(connect(root, readonly=True)) as db:
            as_json({"projets": projects.listing(root, cfg, db)})
    elif args.command == "read":
        if not vault.CARD_ID.fullmatch(args.id):
            return 2
        path = root / "search" / f"{args.id}.md"
        if not path.is_file():
            return 2
        print(path.read_text(), end="")
    elif args.command in ("status", "source"):
        with contextlib.closing(connect(root, readonly=True)) as db:
            if args.command == "status":
                as_json(status(db, cfg, root))
            elif vault.CITATION.fullmatch(args.ref):
                rows = db.execute(
                    "SELECT source,project,conversation,mid,revision,date,link FROM messages"
                )
                match = next(
                    (
                        row
                        for row in rows
                        if vault.reference(row) == args.ref
                        and not sources.excluded(
                            cfg, row["source"], row["project"], row["conversation"]
                        )
                    ),
                    None,
                )
                if match:
                    source_info = {
                        field: match[field]
                        for field in ("source", "conversation", "date", "link")
                    }
                    if match["source"] == TRANSCRIPT_SOURCE:
                        document = db.execute(
                            "SELECT metadata FROM transcripts WHERE id=?",
                            (match["conversation"],),
                        ).fetchone()
                        if document:
                            metadata = json.loads(document["metadata"])
                            source_info.update(
                                position=transcripts.position(match["mid"]),
                                fichier=metadata["path"],
                                date_origine=metadata["date_origin"],
                            )
                    as_json(source_info)
                else:
                    return 2
            else:
                return 2
    else:
        try:
            with (
                lock(root),
                contextlib.closing(connect(root, simulation=args.dry_run)) as db,
            ):
                return work(args, root, cfg, db)
        except BlockingIOError:
            as_json({"état": "un traitement détient déjà le verrou"})
            return 0 if args.scheduled or args.triggered else 75
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        # The exception message can include an input path or a response body.
        print(f"Échec de la commande ({type(exc).__name__}).", file=sys.stderr)
        sys.exit(1)
