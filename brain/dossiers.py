"""Reviewed local dossiers and their search entry points."""

import collections
import json
import re

from .consolidate import words
from .core import safe_text
from .sources import excluded

SLUG = re.compile(r"[a-z0-9][a-z0-9-]{0,69}\Z")
LABELS = ("Demandé", "Contexte", "Rapporté par l’assistant", "À vérifier", "Correction")
QUESTION_WORDS = {
    "avait",
    "ce",
    "ces",
    "choix",
    "date",
    "dates",
    "decide",
    "decision",
    "donne",
    "finalement",
    "il",
    "nous",
    "on",
    "pourquoi",
    "qu",
    "que",
    "quel",
    "quelle",
    "quelles",
    "quels",
    "reference",
    "references",
    "retenu",
    "sa",
    "se",
    "ses",
    "son",
    "sur",
    "tu",
}


def checked_text(value, limit):
    if not isinstance(value, str) or not value or len(value) > limit:
        raise ValueError("texte vide ou trop long")
    if not safe_text(value, limit) or re.search(r"https?://|[\[\]<>`]", value):
        raise ValueError("texte non admissible")
    return " ".join(value.split())


def render(folder, manifest, db, cfg, reference):
    project = manifest["project"]
    if not SLUG.fullmatch(project) or not SLUG.fullmatch(folder.stem):
        raise ValueError("identifiant de projet ou de dossier invalide")
    title = checked_text(manifest["title"], 110)
    aliases = [checked_text(alias, 60) for alias in manifest["aliases"]]
    outside_scope = [
        checked_text(alias, 60) for alias in manifest.get("alias_exclusions", [])
    ]
    notes = manifest["notes"]
    entries = [
        *manifest["overview"],
        *(entry for note in notes for entry in note["entries"]),
    ]
    needed = {ref for entry in entries for ref in entry["refs"]}
    evidence = {}
    for row in db.execute(
        "SELECT source,conversation,mid,revision,date FROM messages WHERE project=?",
        (project,),
    ):
        ref = reference(row)
        if ref in needed and not excluded(
            cfg, row["source"], project, row["conversation"]
        ):
            evidence[ref] = row
    if not needed or not needed <= evidence.keys():
        raise ValueError("référence absente, hors projet ou exclue")

    def note_lines(items):
        lines = []
        for item in items:
            label = item["status"]
            if label not in LABELS or not item["refs"]:
                raise ValueError("statut ou source manquante")
            detail = checked_text(item["text"], 600)
            citations = " ; ".join(
                f"{evidence[ref]['source']} · {evidence[ref]['date'][:10]} · {ref}"
                for ref in dict.fromkeys(item["refs"])
            )
            lines.append(f"- **{label}** · {detail} ({citations})")
        return lines

    def header(name, items, primary=False):
        date = max(evidence[ref]["date"][:10] for item in items for ref in item["refs"])
        metadata = [
            "---",
            f"projet: {json.dumps(project)}",
            f"dernière_source: {date}",
        ]
        if primary:
            metadata.append(
                f"alias_recherche: {json.dumps(aliases, ensure_ascii=False)}"
            )
            metadata.append(
                f"alias_exclus: {json.dumps(outside_scope, ensure_ascii=False)}"
            )
        return metadata + [
            "---",
            "",
            f"# {name}",
            "",
            f"Projet [[Projets/{project}]]",
            "",
        ]

    cid = f"dossier-{folder.stem}"
    overview = header(title, entries, primary=True)
    overview += [
        "## À retenir",
        "",
        *note_lines(manifest["overview"]),
        "",
        "## Sujets liés",
        "",
    ]
    pages = {}
    note_titles = {note["id"]: checked_text(note["title"], 110) for note in notes}
    for note in notes:
        if not SLUG.fullmatch(note["id"]):
            raise ValueError("identifiant de sujet invalide")
        name = note_titles[note["id"]]
        why = checked_text(note["relation"], 200)
        child = f"{cid}-{note['id']}"
        if f"Dossiers/{child}.md" in pages:
            raise ValueError("sujet déjà présent")
        overview.append(f"- [[Dossiers/{child}|{name}]] · {why}")
        lines = header(name, note["entries"])
        lines += [
            f"Dossier [[Dossiers/{cid}|{title}]]",
            "",
            *note_lines(note["entries"]),
        ]
        if note.get("links"):
            lines += ["", "## Liens utiles", ""]
        for other, reason in note.get("links", {}).items():
            if (
                other == note["id"]
                or other not in note_titles
                or not SLUG.fullmatch(other)
            ):
                raise ValueError("lien thématique invalide")
            explanation = checked_text(reason, 200)
            lines.append(
                f"- [[Dossiers/{cid}-{other}|{note_titles[other]}]] · {explanation}"
            )
        pages[f"Dossiers/{child}.md"] = "\n".join(lines) + "\n"
    replaced_ids = set(manifest.get("replaces", []))
    if replaced_ids:
        original = {
            row[0]
            for row in db.execute("SELECT id FROM cards WHERE project=?", (project,))
        }
        if not replaced_ids <= original:
            raise ValueError("fiche d’origine absente ou hors projet")
        overview += ["", "## Anciennes fiches remplacées", ""]
        overview.extend(f"- [[Fiches/{old}]]" for old in sorted(replaced_ids))
    pages[f"Dossiers/{cid}.md"] = "\n".join(overview) + "\n"
    return project, cid, title, pages, replaced_ids


def build(root, db, cfg, reference):
    pages, replacements, errors = {}, {}, []
    projects = collections.defaultdict(list)
    for manifest_path in sorted((root / "dossiers").glob("*.json")):
        try:
            data = json.loads(manifest_path.read_text())
            project, cid, title, notes, replaced_ids = render(
                manifest_path, data, db, cfg, reference
            )
            if replaced_ids & replacements.keys() or pages.keys() & notes.keys():
                raise ValueError("dossier ou remplacement déjà déclaré")
        except (OSError, KeyError, TypeError, ValueError) as exc:
            errors.append({"dossier": manifest_path.stem, "cause": type(exc).__name__})
            continue
        pages.update(notes)
        projects[project].append((cid, title))
        replacements.update(dict.fromkeys(replaced_ids, cid))
    return pages, projects, replacements, errors


def routes(path, query):
    tokens = words(query)
    preferred, outside_scope = [], []
    for file in sorted(path.glob("dossier-*.md")):
        header = file.read_text().split("---", 2)[1:2]
        if not header:
            continue
        fields = dict(
            line.split(": ", 1) for line in header[0].splitlines() if ": " in line
        )
        if "alias_recherche" not in fields:
            continue
        project = words(json.loads(fields["projet"]))
        aliases = map(words, json.loads(fields["alias_recherche"]))
        exclusions = map(words, json.loads(fields.get("alias_exclus", "[]")))
        if project and project <= tokens:
            if any(alias and alias <= tokens for alias in exclusions):
                outside_scope.append(file)
            elif any(alias and alias <= tokens for alias in aliases):
                preferred.append(file)
    return preferred, outside_scope


def replaced(text):
    return "\n> [!note] Fiche remplacée par [[Dossiers/" in text


def recall_lines(text, query, title):
    query_words = words(query)
    tokens = query_words - words(title) - QUESTION_WORDS
    assertions = [line for line in text.splitlines() if line.startswith("- **")]
    ranked = sorted(
        ((len(tokens & words(line.rsplit(" (", 1)[0])), line) for line in assertions),
        key=lambda item: item[0],
        reverse=True,
    )
    selected = [line for score, line in ranked if score] or assertions
    if query_words & {"choisi", "choix", "decide", "decision", "retenu"} and not (
        query_words
        & {"deploiement", "deploye", "deployes", "etat", "realise", "verifier"}
    ):
        demands = [line for line in selected if line.startswith("- **Demandé**")]
        selected = demands or selected
    excerpt = []
    remaining = 1600
    for line in selected[:4]:
        if len(line) + 1 <= remaining:
            excerpt.append(line)
            remaining -= len(line) + 1
    return "\n".join(excerpt)
