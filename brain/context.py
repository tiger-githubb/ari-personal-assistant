"""Select a small, source-checked context from published notes."""

import json
import re

from . import dossiers, sources, vault
from .consolidate import near_duplicate, words
from .core import safe_text, source_reference

MAX_NOTES = 10
LINK = re.compile(
    r"\[\[(?P<path>(?:Projets|Chantiers|Suivi|Dossiers|Fiches|Sources/Echanges)/"
    r"(?P<id>[a-z0-9-]+))(?:#[^|\]]*)?(?:\|(?P<title>[^\]]+))?\]\]"
)
WIKITEXT = re.compile(r"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]")
CLAIM = re.compile(r"^- \*\*(?P<status>[^*]+)\*\* · (?P<text>.+)$")
CITATION = re.compile(
    r"(?P<source>claude-code|codex|chatgpt-web|claude-web|transcriptions?)"
    r" · (?P<date>\d{4}-\d{2}-\d{2}) · "
    r"(?:[^\]`(\n;]+? · )?(?P<ref>[0-9a-f]{12})\b"
)
QUESTION_WORDS = (
    dossiers.QUESTION_WORDS
    | vault.GLOBAL_PROJECT_WORDS
    | words(
        "arrete attendu aujourd hui avant apres ancien besoin confirme confirmation "
        "deploiement dernier detail documents donne donnez demande exemple faire faut "
        "historique initial lire maintenant periode passe point premiere prevoir quand "
        "rapport recent reste retenir retour sais savoir suivi termes trouve verifier "
        "chez dont dans entre durant lorsqu quelle rapporter savait fait "
        "deploye production livre verifie verification "
        "vrai vu"
    )
)
HISTORY_WORDS = {
    "auparavant",
    "historique",
    "chronologie",
    "precedemment",
    "initialement",
}
DECISION_WORDS = {"choisi", "choix", "decide", "decision", "retenu"}
PROOF_WORDS = {"confirme", "confirmation", "deploye", "deploiement", "livre", "verifie"}
DIRECT_STATUSES = {"demandé", "validé", "corrigé", "vérifié", "annulé"}
CONFIRMED_RESULTS = {"vérifié", "action terminée"}


def keywords(value):
    return {
        token.removesuffix("s") if len(token) > 4 else token
        for token in words(value.replace("’", "'")) - QUESTION_WORDS
        if len(token) > 2
        or token.isdigit()
        or token in {"go", "ui", "ux", "qa", "ci", "cd"}
    }


def load_note(path, cid):
    if not vault.CARD_ID.fullmatch(cid):
        return None
    file = path / f"{cid}.md"
    if not file.is_file() or file.is_symlink():
        return None
    try:
        text = file.read_text()
    except OSError:
        return None
    if dossiers.replaced(text):
        return None
    header = text.split("---", 2)
    fields = dict(
        line.split(": ", 1)
        for line in (header[1].splitlines() if len(header) == 3 else [])
        if ": " in line
    )
    try:
        aliases = json.loads(fields.get("alias_projet", "[]"))
    except ValueError:
        aliases = []
    return {
        "fiche": cid,
        "titre": next(
            (line[2:] for line in text.splitlines() if line.startswith("# ")), cid
        ),
        "projet": fields.get("projet", "").strip('"'),
        "type": fields.get("type", "").strip('"'),
        "aliases": aliases,
        "contradiction": "\n> [!warning] Contradiction" in text,
        "texte": text,
    }


def linked_notes(path, seeds, terms):
    targets = {}
    seed_ids = {note["fiche"] for note in seeds}
    if not terms:
        return []
    for seed in seeds[:3]:
        for link in LINK.finditer(seed["texte"]):
            cid = link["id"]
            if cid in seed_ids:
                continue
            score = len(terms & keywords(link["title"] or cid))
            if score:
                targets[cid] = max(score, targets.get(cid, 0))
    return [
        note
        for cid in sorted(targets, key=lambda cid: (-targets[cid], cid))[:MAX_NOTES]
        if (note := load_note(path, cid))
    ]


def candidates(note, terms, history):
    heading = ""
    title_hits = terms & keywords(note["titre"])
    for line in note["texte"].splitlines():
        if line.startswith("## "):
            heading = line[3:]
            continue
        if not history and heading.startswith("Historique"):
            continue
        claim = CLAIM.fullmatch(line)
        if claim is None:
            continue
        text = claim["text"]
        refs = list(CITATION.finditer(text))
        if not refs:
            continue
        original = re.sub(
            r"\s*\(\s*(?:\[\[[^\]]+\||\[)?$",
            "",
            text[: refs[0].start()],
        ).rstrip(" ([")
        statement = safe_text(
            WIKITEXT.sub(lambda link: link[2] or link[1], original), 510
        )
        if not statement:
            continue
        hits = terms & keywords(statement)
        if terms and not hits and not (title_hits and terms <= title_hits):
            continue
        yield {
            "fiche": note["fiche"],
            "titre": note["titre"],
            "rubrique": heading,
            "statut": claim["status"],
            "texte": statement,
            "contradiction": note["contradiction"],
            "hits": hits or title_hits,
            "refs": {ref["ref"]: (ref["source"], ref["date"]) for ref in refs},
        }


def resolve_references(db, cfg, requested):
    found = {}
    if not requested:
        return found
    rows = db.execute(
        "SELECT source, project, conversation, mid, revision, date, role, link FROM messages"
    )
    for row in rows:
        ref = source_reference(row)
        if ref in requested and not sources.excluded(
            cfg, row["source"], row["project"], row["conversation"]
        ):
            found[ref] = {
                "référence": ref,
                "source": row["source"],
                "date": row["date"][:10],
                "rôle": row["role"],
                **({"lien": row["link"]} if row["link"] else {}),
            }
            if len(found) == len(requested):
                break
    return found


def rank_candidates(notes, terms, history, broad):
    ranked = []
    for index, note in enumerate(notes):
        if broad and index > 0:
            break
        for item in candidates(note, terms, history):
            score = 4 * len(item["hits"]) + int(index == 0) * 2
            if item["rubrique"] in (
                "Synthèse",
                "Suites et engagements",
                "Vue d’ensemble",
            ):
                score += 2
            ranked.append((score, item))
    ranked.sort(key=lambda entry: entry[0], reverse=True)
    return [item for _, item in ranked[:32]]


def collect(root, cfg, db, query, limit=6, before=None, text_only=False):
    query = safe_text(query, 350).replace("’", "'")
    packet = {"état": "aucune source pertinente", "fiches": [], "passages": []}
    if not query:
        return packet
    if before:
        packet["sources_jusqu_au"] = before.isoformat()
    engine, hits = vault.search(root, cfg, query, 5, text_only=text_only)
    packet["moteur"] = engine
    path = root / "search"
    seeds = [note for hit in hits if (note := load_note(path, hit["fiche"]))]
    if not seeds:
        return packet
    declared, chapters = vault.project_candidates(root, path, query)
    query_words = words(query)
    requested_projects = {
        note["projet"]
        for file in declared + chapters
        if (note := load_note(path, file.stem))
    }
    requested_projects.update(
        plan.stem
        for plan in (root / "taxonomies").glob("*.json")
        if words(plan.stem) <= query_words and (path / f"{plan.stem}.md").is_file()
    )
    if not requested_projects:
        requested_projects = {
            note["projet"]
            for note in seeds
            if note["projet"] and words(note["projet"]) <= query_words
        }
    if requested_projects:
        packet["projets"] = sorted(requested_projects)
    if requested_projects:
        seeds = [note for note in seeds if note["projet"] in requested_projects]
    if not seeds:
        return packet
    ignored = set()
    for project in requested_projects:
        ignored.update(keywords(project))
        if hub := load_note(path, project):
            ignored.update(term for alias in hub["aliases"] for term in keywords(alias))
    terms = keywords(query) - ignored
    broad = bool(not terms and seeds[0]["type"] in ("projet", "suivi"))
    if not terms and not broad:
        return packet
    adjacent = linked_notes(path, seeds, terms)
    if requested_projects:
        adjacent = [note for note in adjacent if note["projet"] in requested_projects]
    tokens = query_words
    history = bool(before or tokens & HISTORY_WORDS or {"origine", "avant"} & tokens)
    ranked = rank_candidates((seeds + adjacent)[:MAX_NOTES], terms, history, broad)
    verified = resolve_references(
        db, cfg, {ref for item in ranked for ref in item["refs"]}
    )
    usable = []
    ignored_refs = set()
    for item in ranked:
        proof = []
        for ref, (label, date) in item["refs"].items():
            real = verified.get(ref)
            if (
                real
                and label in (real["source"], real["source"].removesuffix("s"))
                and date == real["date"]
            ):
                proof.append(real)
            else:
                ignored_refs.add(ref)
        if len(proof) != len(item["refs"]):
            continue
        if before and any(evidence["date"] > before.isoformat() for evidence in proof):
            continue
        item["preuves"] = proof
        del item["refs"]
        usable.append(item)
    if ignored_refs:
        packet["références_écartées"] = len(ignored_refs)
    if not usable:
        return packet

    if tokens & DECISION_WORDS and not (tokens & PROOF_WORDS or history):
        direct = [item for item in usable if item["statut"].lower() in DIRECT_STATUSES]
        direct_hits = set().union(*(item["hits"] for item in direct))
        all_hits = set().union(*(item["hits"] for item in usable))
        if direct and (broad or direct_hits == all_hits):
            usable = direct
    connected = [item for item in usable if len(item["hits"]) > 1]
    if connected:
        connected_terms = set().union(*(item["hits"] for item in connected))
        connected_refs = {
            proof["référence"] for item in connected for proof in item["preuves"]
        }
        usable = [
            item
            for item in usable
            if len(item["hits"]) > 1
            or item["hits"] - connected_terms
            or any(proof["référence"] in connected_refs for proof in item["preuves"])
        ]
    picked, covered = [], set()
    while usable and len(picked) < limit:
        choice = max(
            range(len(usable)),
            key=lambda index: (len(usable[index]["hits"] - covered), -index),
        )
        item = usable.pop(choice)
        if any(
            item["statut"].lower() == previous["statut"].lower()
            and near_duplicate(item["texte"], previous["texte"])
            for previous in picked
        ):
            continue
        covered.update(item.pop("hits"))
        picked.append(item)
    packet["passages"] = picked
    packet["fiches"] = list(dict.fromkeys(item["fiche"] for item in picked))
    packet["état"] = "sourcé"
    limits = []
    if terms - covered and not broad:
        limits.append(
            "Le contexte ne couvre que les éléments retrouvés avec une source."
        )
    if tokens & PROOF_WORDS and not any(
        item["statut"].lower() in CONFIRMED_RESULTS
        and any(row["rôle"] in ("user", "participant") for row in item["preuves"])
        for item in picked
    ):
        limits.append(
            "Le contexte ne confirme pas un résultat vérifié ni un déploiement."
        )
    if any(item["contradiction"] for item in picked):
        limits.append("Une fiche signale une contradiction à trancher.")
    if limits:
        packet["état"] = "partiel"
        packet["limites"] = limits
    return packet


def hook_text(packet):
    lines = []
    remaining = 2100
    for item in packet["passages"]:
        citations = " ; ".join(
            f"{row['source']} · {row['date']} · {row['référence']}"
            for row in item["preuves"]
        )
        line = f"- {item['statut']} · {item['texte']} ({citations})"
        if len(line) + 1 <= remaining:
            lines.append(line)
            remaining -= len(line) + 1
    if not lines:
        return (
            "The Brain · aucune source pertinente retrouvée. "
            "Signale cette limite si la réponse porte sur un fait passé."
        )
    return "\n".join(
        [
            "The Brain · contexte sourcé",
            (
                "Cite la date et la référence de chaque affirmation. Garde le statut "
                "des demandes, propositions et résultats rapportés."
            ),
            *lines,
            *packet.get("limites", []),
            "Fiches : " + ", ".join(packet["fiches"]),
        ]
    )
