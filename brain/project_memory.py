"""Project overviews that condense reviewed context and group the existing evidence."""

import collections
import json
from itertools import groupby

from . import tracking
from .consolidate import near_duplicate
from .core import safe_text, slug, source_reference
from .dossiers import SLUG, checked_text
from .sources import excluded

UNSORTED = "a-classer"
RANKS = {
    ("validé", "user"): 0,
    ("déclaré", "user"): 1,
    ("validé", "participant"): 0,
    ("déclaré", "participant"): 1,
    ("à confirmer", "user"): 2,
    ("proposé", "user"): 3,
}
REVIEWED = {"Contexte", "Demandé", "Validé", "Rapporté", "À vérifier"}


def date_of(row):
    return row["date"][:10]


def note_header(title, project, kind, date, **fields):
    props = {"projet": project, "type": kind, "dernière_source": date, **fields}
    return [
        "---",
        *(
            f"{key}: {json.dumps(value, ensure_ascii=False)}"
            for key, value in props.items()
        ),
        "---",
        "",
        f"# {title}",
        "",
    ]


def references(rows):
    return " ; ".join(
        f"{row['source']} · {date_of(row)} · {source_reference(row)}" for row in rows
    )


def thematic_groups(thresholds, cards, forced):
    groups = collections.defaultdict(list)
    candidates_by_card = []
    contexts = collections.defaultdict(collections.Counter)
    for card in cards:
        conversation = (card["source"], card["conversation"])
        if theme := forced.get(card["project"]):
            groups[theme].append(card)
            continue
        title = f"-{slug(card['topic'])}-"
        supporting = f"-{slug(card['summary'])}-"
        scores = {}
        for key, terms in thresholds.items():
            matches = [weight for term, weight in terms if term in title]
            second = [weight for term, weight in terms if term in supporting]
            if matches or any(weight > 1 for weight in second):
                scores[key] = (max(matches, default=0), sum(matches), sum(second))
        if not scores:
            candidates_by_card.append((card, conversation, ()))
            continue
        best = [key for key, score in scores.items() if score == max(scores.values())]
        if len(best) == 1:
            groups[best[0]].append(card)
            if scores[best[0]][0]:
                contexts[conversation][best[0]] += 1
        else:
            candidates_by_card.append((card, conversation, best))
    for card, conversation, candidates in candidates_by_card:
        ranked = [
            (key, count)
            for key, count in contexts[conversation].most_common()
            if not candidates or key in candidates
        ]
        lead = ranked[0][1] if ranked else 0
        next_count = ranked[1][1] if len(ranked) > 1 else 0
        theme = (
            ranked[0][0] if lead >= 4 and lead >= 3 * max(1, next_count) else UNSORTED
        )
        groups[theme].append(card)
    return groups


def source_rows(db, projects, cfg):
    placeholders = ",".join("?" for _ in projects)
    rows = db.execute(
        f"""
        SELECT m.source,m.project,m.conversation,m.mid,m.revision,m.date,m.role
        FROM messages m WHERE m.project IN ({placeholders})
        ORDER BY m.date, m.seq
        """,
        projects,
    )
    return [
        row
        for row in rows
        if not excluded(cfg, row["source"], row["project"], row["conversation"])
    ]


def card_rows(db, projects, cfg):
    placeholders = ",".join("?" for _ in projects)
    rows = db.execute(
        f"""
        SELECT c.id,c.project,c.topic,c.kind,f.status,f.summary,f.correction,
               m.source,m.conversation,m.mid,m.revision,m.date,m.role,m.seq,
               instr(lower(j.excerpt),lower(f.summary)) > 0 AS copied
        FROM cards c JOIN active_facts f ON f.card=c.id
                     JOIN jobs j ON j.id=f.job JOIN messages m ON m.seq=j.seq
        WHERE c.project IN ({placeholders})
        ORDER BY c.id, m.date DESC, j.id DESC, f.summary
        """,
        projects,
    )
    return {
        cid: available
        for cid, items in groupby(rows, key=lambda row: row["id"])
        if (
            available := [
                row
                for row in items
                if not excluded(cfg, row["source"], row["project"], row["conversation"])
                and safe_text(row["summary"], 600)
                and safe_text(row["topic"], 110)
            ]
        )
    }


def examples(cards, facts, terms, reviewed):
    ranked = []
    for card in cards:
        rows = facts[card["id"]]
        active_status = "validé" if card["kind"] == "décision" else "déclaré"
        correction = max((row["date"] for row in rows if row["correction"]), default="")
        candidates = [
            row
            for row in rows
            if row["date"] >= correction and row["status"] == active_status
        ]
        if not candidates:
            continue
        if card["kind"] in ("préférence", "décision", "fait") and any(
            not near_duplicate(candidates[0]["summary"], row["summary"])
            for row in candidates[1:]
        ):
            continue
        candidate = min(
            candidates, key=lambda row: RANKS.get((row["status"], row["role"]), 4)
        )
        if candidate["copied"] or source_reference(candidate) in reviewed:
            continue
        summary = f"-{slug(candidate['summary'])}-"
        if not any(term in summary for term, _ in terms):
            continue
        rank = RANKS.get((candidate["status"], candidate["role"]), 4)
        if rank < 2:
            ranked.append((rank, candidate))
    ranked.sort(key=lambda item: item[1]["date"], reverse=True)
    ranked.sort(key=lambda item: item[0])
    output = []
    seen_sources = set()
    for _, row in ranked:
        source = source_reference(row)
        if source in seen_sources or any(
            near_duplicate(row["summary"], item["summary"]) for item in output
        ):
            continue
        seen_sources.add(source)
        output.append(row)
        if len(output) >= 5:
            break
    return output


def reviewed_lines(items, sources):
    lines = []
    for item in items:
        status = item["status"]
        detail = checked_text(item["text"], 680)
        ids = list(dict.fromkeys(item["refs"]))
        if status not in REVIEWED or not ids or any(ref not in sources for ref in ids):
            raise ValueError("synthèse sans statut valide ou référence admissible")
        lines.append(
            f"- **{status}** · {detail} ({references(sources[ref] for ref in ids)})"
        )
    return lines


def render(root, plan, db, cfg, members, project_dossiers):
    project = plan["project"]
    if not SLUG.fullmatch(project):
        raise ValueError("identifiant de projet invalide")
    title = checked_text(plan["title"], 100)
    aliases = [checked_text(alias, 60) for alias in plan.get("aliases", [project])]
    themes = {theme["id"]: theme for theme in plan["themes"]}
    if (
        len(themes) != len(plan["themes"])
        or UNSORTED in themes
        or any(not SLUG.fullmatch(key) for key in themes)
    ):
        raise ValueError("identifiant de chantier invalide ou dupliqué")
    attached = plan.get("members", {})
    if project in attached or any(
        not SLUG.fullmatch(key) or value not in themes
        for key, value in attached.items()
    ):
        raise ValueError("rattachement de projet invalide")
    projects = (project, *attached)
    local = source_rows(db, projects, cfg)
    if not local:
        return {}, None
    sources = {source_reference(row): row for row in local}
    briefs_path = root / "syntheses" / f"{project}.json"
    briefs = json.loads(briefs_path.read_text()) if briefs_path.is_file() else {}
    eligible = {cid for name in projects for cid, _ in members.get(name, [])}
    facts = card_rows(db, projects, cfg)
    cards = [rows[0] for cid, rows in facts.items() if cid in eligible]

    # Long, specific phrases win over broad terms. Ties go to the review backlog.
    thresholds = {}
    for key, theme in themes.items():
        terms = [slug(term) for term in theme["terms"]]
        thresholds[key] = [
            (f"-{term}-", (term.count("-") + 1) ** 2) for term in set(terms) if term
        ]
    groups = thematic_groups(thresholds, cards, attached)
    themes[UNSORTED] = {"title": "Fiches à classer"}
    chat_count = len({(row["source"], row["conversation"]) for row in local})
    first_date, last_date = date_of(local[0]), date_of(local[-1])
    archived = sum(len(cards) for cards in groups.values())
    referenced_chats = {
        (row["source"], row["conversation"])
        for rows in facts.values()
        for row in rows
        if row["id"] in eligible
    }
    pages = {}
    try:
        follow_up, tracking_report = tracking.render(
            root, project, title, themes, sources, facts, eligible
        )
    except (OSError, KeyError, TypeError, ValueError) as exc:
        follow_up = None
        tracking_report = {"erreur": type(exc).__name__}
    if follow_up:
        pages[f"Suivi/{project}-suivi.md"] = follow_up
    hub = note_header(title, project, "projet", last_date, alias_projet=aliases)
    if follow_up or (root / "search" / f"{project}-suivi.md").is_file():
        hub += [f"[[Suivi/{project}-suivi|État courant et engagements]]", ""]
    hub += [
        "## Vue d’ensemble",
        "",
        *reviewed_lines(briefs.get("overview", []), sources),
        "",
        "## Chantiers",
        "",
    ]
    archive_id = f"{project}-index"
    archive = [
        f"# Index des fiches · {title}",
        "",
        f"[[Projets/{project}|Retour à la vue d’ensemble]]",
        "",
    ]
    for key, theme in themes.items():
        matching = groups.get(key, [])
        review = briefs.get("themes", {}).get(key, [])
        if not matching and not review:
            continue
        name = checked_text(theme["title"], 110)
        count = len(matching)
        anchor = f"{project}-{key}"
        archive += [f"## {name}", ""]
        archive.extend(
            f"- [[Fiches/{card['id']}|{card['topic']}]]"
            for card in sorted(matching, key=lambda row: row["topic"].casefold())
        )
        archive.append("")
        if key == UNSORTED:
            continue
        hub.append(f"- [[Chantiers/{anchor}|{name}]] · {count} fiches")
        reviewed_refs = {ref for item in review for ref in item["refs"]}
        representative = examples(matching, facts, thresholds[key], reviewed_refs)
        citations = reviewed_lines(review, sources)
        chapter_date = max((date_of(card) for card in matching), default=last_date)
        chapter = note_header(f"{title} · {name}", project, "chantier", chapter_date)
        chapter += [f"[[Projets/{project}|Vue d’ensemble du projet]]"]
        if follow_up:
            chapter += [f"[[Suivi/{project}-suivi|État courant et engagements]]"]
        chapter += [""]
        if citations:
            chapter += ["## Synthèse", "", *citations, ""]
        for cid, label in project_dossiers.get(project, []):
            if any(term in f"-{slug(label)}-" for term, _ in thresholds[key]):
                chapter += [f"[[Dossiers/{cid}|{label}]]", ""]
        if representative:
            chapter += ["## Repères extraits à relire", ""]
            for row in representative:
                chapter.append(
                    f"- **{row['status'].capitalize()}** · {row['summary']} "
                    f"({references([row])}) · [[Fiches/{row['id']}|Fiche]]"
                )
            chapter.append("")
        chapter += ["## Relations avec les autres chantiers", ""]
        for other, description in theme.get("links", {}).items():
            if other not in themes or other == key:
                raise ValueError("référence de chantier inconnue")
            if groups.get(other) or briefs.get("themes", {}).get(other):
                label = checked_text(themes[other]["title"], 110)
                reason = checked_text(description, 240)
                chapter.append(f"- [[Chantiers/{project}-{other}|{label}]] · {reason}")
        chapter += [
            "",
            f"[[Archives/{archive_id}#{name}|Index de ce chantier]] · {count} fiches",
        ]
        pages[f"Chantiers/{anchor}.md"] = "\n".join(chapter) + "\n"

    if project_dossiers.get(project):
        hub += ["", "## Dossiers détaillés", ""]
        hub.extend(
            f"- [[Dossiers/{cid}|{name}]]" for cid, name in project_dossiers[project]
        )
    hub += [
        "",
        "## Couverture et sources",
        "",
        (
            f"Les archives locales du périmètre couvrent {chat_count} conversations et "
            f"{len(local)} messages entre le {first_date} et le {last_date}."
        ),
        f"{len(referenced_chats)} conversations alimentent déjà les fiches de ce périmètre.",
        (
            f"[[Archives/{archive_id}|Index des {archived} fiches]] · "
            f"{len(groups[UNSORTED])} restent à classer."
        ),
    ]
    reviewed = [
        *briefs.get("overview", []),
        *(entry for entries in briefs.get("themes", {}).values() for entry in entries),
    ]
    if reviewed:
        latest = max(date_of(sources[ref]) for item in reviewed for ref in item["refs"])
        hub += [f"Les sources relues pour les synthèses vont jusqu’au {latest}."]
    pages[f"Projets/{project}.md"] = "\n".join(hub) + "\n"
    pages[f"Archives/{archive_id}.md"] = "\n".join(archive) + "\n"
    return pages, {
        "conversations": chat_count,
        "messages": len(local),
        "fiches": archived,
        "conversations_sourcées": len(referenced_chats),
        "à_classer": len(groups[UNSORTED]),
        "chantiers": sum(path.startswith("Chantiers/") for path in pages),
        "synthèses_relues": len(briefs.get("themes", {})),
        "suivi": tracking_report,
    }


def build(root, db, cfg, projects, project_dossiers):
    pages, hubs, reports = {}, {}, {}
    for path in sorted((root / "taxonomies").glob("*.json")):
        try:
            plan = json.loads(path.read_text())
            project = plan["project"]
            project_pages, report = render(
                root, plan, db, cfg, projects, project_dossiers
            )
            if project in hubs or project_pages.keys() & pages.keys():
                raise ValueError("projet ou page en double")
        except (OSError, KeyError, TypeError, ValueError) as exc:
            reports[path.stem] = {"erreur": type(exc).__name__}
            continue
        if report:
            pages.update(project_pages)
            hubs[project] = project
            reports[project] = report
    return pages, hubs, reports
