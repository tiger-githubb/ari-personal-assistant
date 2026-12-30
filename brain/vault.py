import collections
import json
import os
import re
import subprocess
from pathlib import Path

from . import dossiers, project_memory, prune, tracking, transcripts
from .consolidate import near_duplicate, words
from .core import (
    LOCAL_SOURCES,
    TRANSCRIPT_SOURCE,
    atomic,
    digest,
    file_digest,
    safe_text,
    set_setting,
    setting,
    slug,
)
from .core import source_reference as reference
from .sources import excluded

CARD_ID = re.compile(r"[a-z0-9-]{1,180}\Z")
CITATION = re.compile(r"[a-z0-9]{12}\Z")
LOCAL_LABELS = {"claude-code": "Claude Code", "codex": "Codex"}


def refs(row):
    label = f"{row['source']} · {row['date'][:10]} · {reference(row)}"
    if row["source"] == TRANSCRIPT_SOURCE:
        anchor = transcripts.position(row["mid"])
        return (
            f"[[Sources/Echanges/{row['conversation']}|"
            f"transcription · {row['date'][:10]} · {anchor} · {reference(row)}]]"
        )
    return f"[{label}]({row['link']})" if row["link"] else label


def facts(db, cid):
    return db.execute(
        """SELECT f.*,m.source,m.conversation,m.mid,m.revision,m.date,m.link
           FROM active_facts f JOIN jobs j ON j.id=f.job JOIN messages m ON m.seq=j.seq
           WHERE f.card=? ORDER BY m.date, m.seq, f.summary""",
        (cid,),
    ).fetchall()


def render(card, rows, replacement=None):
    groups = []
    for row in rows:
        same = next(
            (
                g
                for g in groups
                if g[-1]["status"] == row["status"]
                and near_duplicate(g[-1]["summary"], row["summary"])
            ),
            None,
        )
        if same is None:
            groups.append([row])
        else:
            same.append(row)
    current_status = ("validé",) if card["kind"] == "décision" else ("déclaré",)
    revisions = [row["date"] for row in rows if row["correction"]]
    cutoff = max(revisions, default="")
    active, history, proposals = [], [], []
    for group in groups:
        if group[-1]["status"] not in current_status:
            proposals.append(group)
        elif group[-1]["date"] < cutoff:
            history.append(group)
        else:
            active.append(group)
    conflict = len(active) > 1 and card["kind"] in ("décision", "préférence", "fait")
    body = [
        "---",
        f"projet: {json.dumps(card['project'], ensure_ascii=False)}",
        f"type: {json.dumps(card['kind'], ensure_ascii=False)}",
        f"dernière_source: {rows[-1]['date'][:10]}",
        "---",
        "",
        f"# {card['topic']}",
        "",
        f"Projet [[Projets/{card['project']}|{card['project']}]]",
    ]
    if replacement:
        body += [
            "",
            (
                f"> [!note] Fiche remplacée par [[Dossiers/{replacement}]]. "
                "Les extraits ci-dessous sont conservés pour l’historique."
            ),
        ]
    elif conflict:
        body += [
            "",
            "> [!warning] Contradiction à vérifier entre les sources ci-dessous.",
        ]
    for title, items in (
        ("Extraction historique", active) if replacement else ("État", active),
        ("Historique des corrections", history),
        ("Propositions et éléments à confirmer", proposals),
    ):
        if not items:
            continue
        body += ["", f"## {title}", ""]
        for group in reversed(items):
            latest = group[-1]
            refs_text = " ; ".join(dict.fromkeys(refs(row) for row in reversed(group)))
            body.append(f"- **{latest['status']}** · {latest['summary']} ({refs_text})")
    return "\n".join(body) + "\n", conflict


class Git:
    def __init__(self, folder):
        self.folder = folder
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")} | {
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1",
        }

    def call(self, *args, data=None, check=True):
        return subprocess.run(
            [
                "/usr/bin/git",
                "-c",
                "core.hooksPath=/dev/null",
                "-C",
                self.folder,
                *args,
            ],
            capture_output=True,
            input=data,
            check=check,
            env=self.env,
            timeout=30,
        )

    def stage(self, relative, data):
        key = (
            self.call("hash-object", "-w", "--stdin", data=data.encode())
            .stdout.decode()
            .strip()
        )
        self.call("update-index", "--add", "--cacheinfo", f"100644,{key},{relative}")

    def commit(self):
        diff = self.call("diff", "--cached", "--quiet", check=False)
        if diff.returncode == 1:
            self.call(
                "-c",
                "user.name=The Brain",
                "-c",
                "user.email=the-brain@localhost",
                "-c",
                "commit.gpgSign=false",
                "commit",
                "-m",
                "Actualiser la mémoire locale",
            )
        elif diff.returncode != 0:
            diff.check_returncode()

    def head(self):
        return (
            self.call("rev-parse", "--short", "HEAD", check=False)
            .stdout.decode()
            .strip()
        )


def entity_link(folder, name):
    return (
        f"Sources/{folder}/{slug(name)[:50] or 'entite'}-{digest(name.casefold())[:8]}"
    )


def transcript_notes(db, cfg):
    pages = {}
    projects = collections.defaultdict(list)
    entities = collections.defaultdict(list)
    index = ["# Échanges", "", "## Réunions, appels et événements", ""]
    documents = [
        (row["id"], json.loads(row["metadata"]))
        for row in db.execute("SELECT id,metadata FROM transcripts")
    ]
    for cid, meta in sorted(
        documents, key=lambda doc: (doc[1]["date"], doc[0]), reverse=True
    ):
        project = meta["project"]
        title = meta["title"] or "Échange"
        date = meta["date"]
        if excluded(cfg, TRANSCRIPT_SOURCE, project, cid, meta["path"], title):
            continue
        stem = f"Sources/Echanges/{cid}"
        entry = f"- {date} · [[{stem}|{title}]]"
        index.append(entry)
        projects[project].append(entry)
        page = [
            "---",
            f"projet: {json.dumps(project, ensure_ascii=False)}",
            "type: échange",
            f"dernière_source: {date}",
            "---",
            "",
            f"# {title}",
            "",
            f"{meta['kind']} · {date} · {meta['date_origin']}",
            "",
            f"Projet [[Projets/{project}|{project}]]",
            "",
        ]
        for folder, key, names in (
            ("Personnes", "Participants", meta["participants"]),
            ("Clients", "Client", (meta["client"],) if meta["client"] else ()),
            ("Sujets", "Sujets", meta["topics"]),
        ):
            if names:
                links = []
                for name in names:
                    path = entity_link(folder, name)
                    links.append(f"[[{path}|{name}]]")
                    entities[path, name].append(entry)
                page.extend((key + " · " + ", ".join(links), ""))
        facts = db.execute(
            """SELECT f.summary,f.status,c.id,c.kind,c.topic,
                      m.source,m.conversation,m.mid,m.revision,m.date,m.link
               FROM facts f JOIN cards c ON c.id=f.card
               JOIN jobs j ON j.id=f.job JOIN messages m ON m.seq=j.seq
               WHERE m.source=? AND m.conversation=?
               ORDER BY m.seq,f.summary""",
            (TRANSCRIPT_SOURCE, cid),
        ).fetchall()
        groups = collections.defaultdict(list)
        for fact in facts:
            if fact["kind"] == "question":
                section = "Questions ouvertes"
            elif fact["status"] in ("proposé", "à confirmer"):
                section = "Pistes et éléments à confirmer"
            elif fact["kind"] == "tâche":
                section = "Engagements"
            elif fact["kind"] == "décision":
                section = "Décisions"
            else:
                section = "Contexte et faits relevés"
            groups[section].append(fact)
        if facts:
            first = next((f for f in facts if f["status"] == "validé"), facts[0])
            page.extend(
                (f"- **{first['status']}** · {first['summary']} ({refs(first)})", "")
            )
        elif db.execute(
            """SELECT 1 FROM jobs j JOIN messages m ON m.seq=j.seq
               WHERE m.source=? AND m.conversation=? AND j.done=0 LIMIT 1""",
            (TRANSCRIPT_SOURCE, cid),
        ).fetchone():
            page.extend(("- **Analyse en cours**", ""))
        for section, grouped in groups.items():
            page.extend((f"## {section}", ""))
            seen = set()
            for fact in grouped:
                key = (fact["id"], fact["status"], fact["summary"])
                if key in seen:
                    continue
                seen.add(key)
                mark = "- [ ]" if section == "Engagements" else "-"
                page.append(
                    f"{mark} [[Fiches/{fact['id']}|{fact['topic']}]] · {fact['summary']} ({refs(fact)})"
                )
            page.append("")
        pages[f"{stem}.md"] = "\n".join(page).rstrip() + "\n"
    for (path, name), entries in entities.items():
        pages[f"{path}.md"] = "\n".join([f"# {name}", "", *entries]) + "\n"
    if projects:
        pages["Sources/Echanges.md"] = "\n".join(index) + "\n"
    return pages, projects


def graph_notes(db, cfg, members, project_dossiers):
    by_source = collections.defaultdict(lambda: collections.defaultdict(list))
    by_project = collections.defaultdict(list)
    rows = db.execute(
        """SELECT source,project,substr(MIN(date),1,7) AS first_month,
                  COUNT(DISTINCT conversation) AS conversations, COUNT(*) AS messages
           FROM messages WHERE source IN (?, ?) GROUP BY source,project
           ORDER BY project""",
        LOCAL_SOURCES,
    )
    for row in rows:
        source, project, period = row["source"], row["project"], row["first_month"]
        if (
            not CARD_ID.fullmatch(project)
            or excluded(cfg, source, project)
            or not safe_text(project, 90)
        ):
            continue
        by_source[source][period].append(row)
        by_project[project].append(row)

    pages, transcript_projects = transcript_notes(db, cfg)
    overview = ["# Carte de la mémoire", "", "## Sources locales", ""]
    for source, name in LOCAL_LABELS.items():
        periods = by_source[source]
        if not periods:
            continue
        total = sum(
            row["messages"] for projects in periods.values() for row in projects
        )
        overview.append(f"- [[Sources/{name}]] · {total} messages")
        index = [f"# {name}", "", "## Mois du premier échange par projet", ""]
        for period, projects in sorted(periods.items(), reverse=True):
            path = f"Sources/{source}/{period}"
            index.append(f"- [[{path}|{period}]] · {len(projects)} projets")
            pages[f"{path}.md"] = (
                "\n".join(
                    [f"# {name} · {period}", ""]
                    + [f"- [[Projets/{p['project']}|{p['project']}]]" for p in projects]
                )
                + "\n"
            )
        pages[f"Sources/{name}.md"] = "\n".join(index) + "\n"
    if transcript_projects:
        overview.append("- [[Sources/Echanges|Réunions, appels et événements]]")
    pages["Carte.md"] = "\n".join(overview) + "\n"
    for project in sorted(
        members.keys()
        | by_project.keys()
        | transcript_projects.keys()
        | project_dossiers.keys()
    ):
        body = [f"# {project}", ""]
        if project_dossiers.get(project):
            body += ["## Dossiers de synthèse", ""]
            body += [
                f"- [[Dossiers/{cid}|{title}]]"
                for cid, title in project_dossiers[project]
            ] + [""]
        if by_project[project]:
            body += ["## Archives locales", ""]
            for row in by_project[project]:
                source, period = row["source"], row["first_month"]
                body.append(
                    f"- [[Sources/{source}/{period}|{LOCAL_LABELS[source]}]] · "
                    f"{row['conversations']} sessions, {row['messages']} messages"
                )
            body.append("")
        if transcript_projects.get(project):
            body += ["## Échanges récents", "", *transcript_projects[project][:20], ""]
        if members.get(project):
            body += ["## Fiches sourcées", ""]
            body.extend(
                f"- [[Fiches/{cid}|{topic}]]" for cid, topic in members[project]
            )
        pages[f"Projets/{project}.md"] = "\n".join(body) + "\n"
    return pages


def publish(db, cfg, root, simulate=False):
    vault = Path(cfg["vault"])
    search_dir = root / "search"
    git = Git(vault)
    writes = {}
    archived = []
    graph_writes = {}
    graph_changed = 0
    exchanges_changed = 0
    conflicts = set()
    semantic = set()
    projects = collections.defaultdict(list)
    dossier_pages, project_dossiers, replacements, dossier_errors = dossiers.build(
        root, db, cfg, reference
    )
    cards = db.execute("SELECT * FROM cards ORDER BY project,topic").fetchall()

    for card in cards:
        cid = card["id"]
        rows = facts(db, cid)
        path = vault / "Fiches" / f"{cid}.md"
        current = file_digest(path)
        if not rows:
            projected = search_dir / f"{cid}.md"
            published = card["published"]
            if not current and not published and not projected.exists():
                continue
            if current not in ("", published) or (
                not simulate and not prune.archive(root, path, current, published)
            ):
                conflicts.add(cid)
                projects[card["project"]].append((cid, card["topic"]))
                continue
            if not simulate:
                git.call("update-index", "--force-remove", "--", f"Fiches/{cid}.md")
                projected.unlink(missing_ok=True)
                prune.sync_directory(search_dir)
                writes[cid] = ""
            archived.append(cid)
            continue
        content, contradictory = render(card, rows, replacements.get(cid))
        if contradictory and cid not in replacements:
            semantic.add(cid)
        if cid not in replacements:
            projects[card["project"]].append((cid, card["topic"]))
        new_digest = digest(content)
        if current == new_digest == card["published"]:
            continue
        pending = card["target"].split(",") if card["target"] else []
        if current not in (card["published"], new_digest, *pending):
            conflicts.add(cid)
            continue
        if not simulate:
            with db:
                db.execute(
                    "UPDATE cards SET target=? WHERE id=?",
                    (f"{current},{new_digest}", cid),
                )
            if current != new_digest and not atomic(path, content, expected=current):
                conflicts.add(cid)
                continue
            if file_digest(path) != new_digest:
                conflicts.add(cid)
                continue
            git.stage(f"Fiches/{cid}.md", content)
            # The search projection contains only data produced by this pipeline.
            atomic(search_dir / f"{cid}.md", content)
        writes[cid] = new_digest

    pages = graph_notes(db, cfg, projects, project_dossiers) | dossier_pages
    project_pages, hubs, project_reports = project_memory.build(
        root, db, cfg, projects, project_dossiers
    )
    # Generated project hubs replace the generic graph page; other generated
    # pages (including Archives) retain their own paths.
    previous_hubs = {
        project
        for project, report in project_reports.items()
        if "erreur" in report and (search_dir / f"{project}.md").is_file()
    }
    for project in previous_hubs:
        pages.pop(f"Projets/{project}.md", None)
    pages.update(project_pages)
    if hubs or previous_hubs:
        links = [
            f"- [[Projets/{project}]] · {project_reports[project]['chantiers']} chantiers"
            for project in sorted(hubs)
        ]
        links.extend(f"- [[Projets/{project}]]" for project in sorted(previous_hubs))
        pages["Carte.md"] += "\n## Projets à consulter\n\n" + "\n".join(links) + "\n"
    for relative, text in pages.items():
        path = vault / relative
        projected = None
        if relative.startswith(("Sources/Echanges/", "Dossiers/")):
            projected = search_dir / path.name
        elif relative.startswith("Projets/") and path.stem in hubs:
            projected = search_dir / f"{hubs[path.stem]}.md"
        elif relative.startswith(("Chantiers/", "Suivi/")):
            projected = search_dir / f"{path.stem}.md"
        current = file_digest(path)
        key = (
            f"project:{path.stem}"
            if path.parent.name == "Projets"
            else f"graph:{relative}"
        )
        prev = setting(db, key).split(",")
        target = digest(text)
        if (
            current == target
            and prev == [target]
            and (projected is None or file_digest(projected) == target)
        ):
            continue
        if current not in (target, *prev):
            conflicts.add(relative)
            continue
        if not simulate:
            # Commit the expected replacement before touching the filesystem.
            with db:
                set_setting(db, key, f"{current},{target}")
            if current != target and not atomic(path, text, expected=current):
                conflicts.add(relative)
                continue
            git.stage(relative, text)
            if projected is not None:
                atomic(projected, text)
            graph_writes[key] = target
        graph_changed += 1
        if relative.startswith("Sources/Echanges/"):
            exchanges_changed += 1

    if not simulate:
        git.commit()
        with db:
            db.executemany(
                "UPDATE cards SET published=?,target='' WHERE id=?",
                ((version, cid) for cid, version in writes.items()),
            )
            for key, target in graph_writes.items():
                set_setting(db, key, target)
    return {
        "fiches_modifiées": sorted(cid for cid, version in writes.items() if version),
        "fiches_archivées": sorted(archived),
        "échanges_modifiés": exchanges_changed,
        "pages_graphe_modifiées": graph_changed,
        "conflits_écriture": sorted(conflicts),
        "contradictions": sorted(semantic),
        "erreurs_dossiers": dossier_errors,
        "projets": project_reports,
        "git": None if simulate else git.head(),
    }


def qmd(root, cfg, args, timeout=30):
    env = os.environ.copy()
    env.update(
        {
            "XDG_CACHE_HOME": str(root / "cache"),
            "XDG_CONFIG_HOME": str(root / "qmd-config"),
            "QMD_CONFIG_DIR": str(root / "qmd-config"),
            "INDEX_PATH": str(root / "qmd-index.sqlite"),
            "PATH": f"/opt/homebrew/bin:/usr/local/bin:{env.get('PATH', '/usr/bin:/bin')}",
        }
    )
    return subprocess.run(
        [cfg["node"], cfg["qmd"], *args],
        env=env,
        cwd=root,
        capture_output=True,
        check=False,
        text=True,
        timeout=timeout,
    )


def update_qmd(root, cfg):
    try:
        if not (root / "qmd-config" / "index.yml").exists():
            added = qmd(
                root,
                cfg,
                ["collection", "add", str(root / "search"), "--name", "memoire"],
            )
            if added.returncode:
                return False
        return qmd(root, cfg, ["update"]).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def short_card(projected, cid, query=""):
    lines = projected.read_text().splitlines()
    title = next(
        (line.removeprefix("# ") for line in lines if line.startswith("# ")), cid
    )
    date = next(
        (
            line.split()[-1].strip(chr(34))
            for line in lines
            if line.startswith("dernière_source: ")
        ),
        "",
    )
    project = next(
        (
            json.loads(line.split(": ", 1)[1])
            for line in lines
            if line.startswith("projet: ")
        ),
        "",
    )
    answers = [line for line in lines if line.startswith("- **")]
    if 'type: "suivi"' in lines:
        answer = "\n".join(tracking.preview(lines, query))
    else:
        count = 6 if 'type: "projet"' in lines else 1
        answer = "\n".join(answers[:count])
    conflict = any(line.startswith("> [!warning]") for line in lines)
    return {
        "fiche": cid,
        "projet": project,
        "titre": title,
        "date": date,
        "contradiction": conflict,
        "extrait": answer,
    }


GLOBAL_PROJECT_WORDS = words(
    "about all discussed everything global globally know overview project projects "
    "status summary talked what where whole with work have has had we our on so far "
    "recent latest update updates things thing avancement bilan ensemble globalement "
    "parle parler projet projets sujet sujets resume synthese tout tous toutes quoi "
    "que quels quelles quel quelle connait connais etat avons avions discute discuter "
    "ou sur en est a au aux donne dites moi information informations concernant "
    "sais sait savoir passe apporte point faisons synthétise explique expliquez "
    "contexte infos fais résumé chantiers decisions bases globales"
)


def project_candidates(root, path, query):
    tokens = words(query.replace("’", "'"))
    normalized = f"-{slug(query)}-"
    hubs, chapters = [], []
    for plan_path in sorted((root / "taxonomies").glob("*.json")):
        try:
            plan = json.loads(plan_path.read_text())
            project = plan["project"]
            if not CARD_ID.fullmatch(project):
                continue
            aliases = [words(alias) for alias in plan.get("aliases", [project])]
            matches = [alias for alias in aliases if alias and alias <= tokens]
            hub = path / f"{project}.md"
            if not matches or not hub.is_file():
                continue
            follow_up = path / f"{project}-suivi.md"
            if tracking.matches_follow_up(query) and follow_up.is_file():
                hubs.append(follow_up)
                continue
            if tokens - max(matches, key=len) <= GLOBAL_PROJECT_WORDS:
                hubs.append(hub)
                continue
            if not words(project) <= tokens:
                continue
            ranked = []
            for theme in plan["themes"]:
                if not CARD_ID.fullmatch(theme["id"]):
                    continue
                file = path / f"{project}-{theme['id']}.md"
                terms = {slug(term) for term in theme["terms"]}
                anchors = {slug(term) for term in theme.get("route_terms", [])}
                weights = [
                    (term.count("-") + 1) + (10 if term in anchors else 0)
                    for term in terms
                    if term and f"-{term}-" in normalized
                ]
                if weights and file.is_file():
                    ranked.append((max(weights), sum(weights), file))
            ranked.sort(key=lambda item: item[:2], reverse=True)
            if ranked and (len(ranked) == 1 or ranked[0][:2] > ranked[1][:2]):
                chapters.append(ranked[0][2])
        except (OSError, KeyError, ValueError, TypeError):
            continue
    return hubs, chapters


def search(root, cfg, query, limit, text_only=False):
    query = safe_text(query, 350)
    if not query:
        return "texte", []
    query = query.replace("’", "'")
    path = root / "search"
    ranked = []
    priority, outside_scope = dossiers.routes(path, query)
    selected = {file.stem for file in priority}
    # Project projections are named by their hub ID, while their metadata
    # supplies the configured query aliases.
    hubs, project_files = (
        ([], []) if priority else project_candidates(root, path, query)
    )
    if hubs:
        return "texte", [short_card(file, file.stem, query) for file in hubs[:limit]]
    selected.update(file.stem for file in project_files)

    def in_scope(cid):
        return (
            cid not in selected
            and not any(
                cid == file.stem or cid.startswith(f"{file.stem}-")
                for file in outside_scope
            )
            and (
                not priority
                or any(cid.startswith(f"{file.stem}-") for file in priority)
            )
        )

    if not text_only:
        try:
            result = qmd(
                root,
                cfg,
                ["search", "--json", "-n", str(limit), "-c", "memoire", "--", query],
            )
            if result.returncode == 0:
                matches = json.loads(result.stdout)
                for item in matches:
                    uri = item.get("file") or item.get("path") or ""
                    cid = Path(uri).stem
                    file = path / f"{cid}.md"
                    if (
                        CARD_ID.fullmatch(cid)
                        and file.is_file()
                        and in_scope(cid)
                        and not dossiers.replaced(file.read_text())
                    ):
                        ranked.append(file)
                if ranked:
                    return "qmd", [
                        short_card(file, file.stem, query)
                        for file in (priority + project_files + ranked)[:limit]
                    ]
        except (
            ValueError,
            OSError,
            subprocess.TimeoutExpired,
            AttributeError,
            TypeError,
        ):
            pass
    tokens = words(query)
    scores = []
    for file in path.glob("*.md"):
        if not in_scope(file.stem):
            continue
        text = file.read_text()
        if dossiers.replaced(text):
            continue
        score = len(tokens & words(text))
        if score or slug(query) in file.stem:
            scores.append((score, file))
    scores.sort(key=lambda item: (-item[0], item[1].name))
    files = priority + project_files + [file for _, file in scores[:limit]]
    return "texte", [short_card(file, file.stem, query) for file in files[:limit]]
