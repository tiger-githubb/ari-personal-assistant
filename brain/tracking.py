"""Sourced project milestones, open work, and changes awaiting confirmation."""

import datetime as dt
import json
import re

from .consolidate import words
from .core import slug, source_reference
from .dossiers import QUESTION_WORDS, SLUG, checked_text

DECISIONS = {"Demandé", "Validé", "Corrigé"}
EVENTS = DECISIONS | {"Proposé", "Rapporté", "Vérifié", "Annulé"}
ACTIONS = {
    "demandée": "Action demandée",
    "rapportée ouverte": "Action rapportée ouverte",
    "à vérifier": "Vérification à mener",
    "terminée": "Action terminée",
    "annulée": "Action annulée",
}
CONFIRMING_ROLES = {"user", "participant"}
FOLLOW_UP = re.compile(
    r"\b(?:suivi|engagements?|echeances?|actions? ouvertes?|taches? (?:ouvertes?|en cours)|"
    r"prochaines? (?:etapes?|actions?)|reste[- ]t[- ]il|reste(?:nt)? a|encore a faire|"
    r"ou (?:on )?en (?:est|sommes|etes)|quoi (?:faire|reprendre)|etat courant|"
    r"qui (?:doit )?fai(?:t|re) quoi|point d avancement)\b"
)
REPORTED_RESULT = re.compile(
    r"\b(?:désormais|est maintenant|sont maintenant|a été (?:livré|déployé|réalisé)|"
    r"ont été (?:livrés|déployés|réalisés)|est (?:terminé|en production)|"
    r"sont (?:terminés|en production))\b",
    re.IGNORECASE,
)


def matches_follow_up(query):
    return bool(FOLLOW_UP.search(slug(query).replace("-", " ")))


def preview(lines, query=""):
    sections = {}
    heading = ""
    title = set()
    for line in lines:
        if line.startswith("# "):
            title = words(line[2:])
        elif line.startswith("## "):
            heading = line[3:]
        elif line.startswith("- **"):
            sections.setdefault(heading, []).append(line)
    actions = sections.get("Suites et engagements", [])
    decisions = sections.get("Décisions et derniers états documentés", [])
    signals = sections.get("Changements à relire", [])
    common = words(
        "actuel avancement doit en encore engagements etapes est faire fait il "
        "ouvert ouvertes reste restent statut suivi taches verifier prochaine prochaines"
    )
    tokens = words(query) - title - QUESTION_WORDS - common
    if tokens:
        pool = actions + decisions + signals
        ranked = sorted(
            ((len(tokens & words(line.rsplit(" (", 1)[0])), line) for line in pool),
            key=lambda item: item[0],
            reverse=True,
        )
        relevant = [line for score, line in ranked if score][:5]
        if relevant:
            return relevant
    return [
        *actions[:3],
        *decisions[:2],
        *signals[:1],
    ]


def evidence_for(item, sources):
    refs = list(dict.fromkeys(item["refs"]))
    if not refs or any(ref not in sources for ref in refs):
        raise ValueError("référence du suivi absente, exclue ou hors projet")
    return sorted((sources[ref] for ref in refs), key=lambda row: row["date"])


def refs_label(evidence):
    return " ; ".join(
        f"{row['source']} · {row['date'][:10]} · {source_reference(row)}"
        for row in evidence
    )


def action_line(action, evidence, title):
    state = action["status"]
    detail = checked_text(action["text"], 420)
    if state not in ACTIONS:
        raise ValueError("statut d’action inconnu")
    direct = any(row["role"] in CONFIRMING_ROLES for row in evidence)
    if state in {"demandée", "terminée", "annulée"} and not direct:
        raise ValueError("une action déclarée exige une source directe")
    details = []
    if owner := action.get("owner"):
        details.append(f"Responsable {checked_text(owner, 80)}")
    if due := action.get("due"):
        details.append(f"Échéance {dt.date.fromisoformat(due).isoformat()}")
    suffix = f" · {' · '.join(details)}" if details else ""
    return (
        f"- **{ACTIONS[state]}** · [[#{title}|{title}]] · {detail}"
        f"{suffix} ({refs_label(evidence)})"
    )


def new_signals(facts, eligible, covered_seq, reviewed_refs):
    candidates = []
    for cid, rows in facts.items():
        if cid not in eligible:
            continue
        for row in rows:
            ref = source_reference(row)
            if row["seq"] <= covered_seq or ref in reviewed_refs or row["copied"]:
                continue
            direct = row["role"] in CONFIRMING_ROLES
            if direct and row["correction"]:
                label = "Correction à examiner"
            elif direct and row["kind"] == "décision" and row["status"] == "validé":
                label = "Décision nouvelle à rapprocher"
            elif direct and row["kind"] == "tâche" and row["status"] == "déclaré":
                label = "Action extraite à rapprocher"
            elif row["role"] == "assistant" and REPORTED_RESULT.search(row["summary"]):
                label = "Résultat rapporté à vérifier"
            else:
                continue
            candidates.append((row, label))
            break
    return sorted(candidates, key=lambda item: item[0]["seq"], reverse=True)


def render(root, project, title, themes, sources, facts, eligible):
    path = root / "suivi" / f"{project}.json"
    if not path.is_file():
        return None, {}
    plan = json.loads(path.read_text())
    if not plan["cases"]:
        return None, {}
    watermark = plan["reviewed_through_seq"]
    if type(watermark) is not int or watermark < 0:
        raise ValueError("position du suivi invalide")
    seen_ids = set()
    seen_titles = set()
    evidence_ids = set()
    sections, open_actions, finished_actions, decisions = [], [], [], []
    for case in plan["cases"]:
        key, theme = case["id"], case["theme"]
        case_title = checked_text(case["title"], 105)
        if (
            not SLUG.fullmatch(key)
            or key in seen_ids
            or case_title in seen_titles
            or theme not in themes
        ):
            raise ValueError("sujet de suivi inconnu ou dupliqué")
        seen_ids.add(key)
        seen_titles.add(case_title)
        timeline = []
        for event in case["events"]:
            label = event["status"]
            evidence = evidence_for(event, sources)
            direct = any(row["role"] in CONFIRMING_ROLES for row in evidence)
            if label not in EVENTS or (
                label in DECISIONS | {"Vérifié", "Annulé"} and not direct
            ):
                raise ValueError("événement sans statut ou provenance admissible")
            evidence_ids.update(event["refs"])
            detail = checked_text(event["text"], 510)
            line = f"- **{label}** · {detail} ({refs_label(evidence)})"
            timeline.append((evidence[-1]["date"], label, line))
        if not timeline:
            raise ValueError("sujet de suivi sans historique")
        timeline.sort(key=lambda item: item[0])
        latest = next(
            (item for item in reversed(timeline) if item[1] in DECISIONS | {"Annulé"}),
            timeline[-1],
        )
        decisions.append(f"{latest[2]} · [[#{case_title}|Historique]]")
        chapter = checked_text(themes[theme]["title"], 110)
        sections += [
            f"### {case_title}",
            "",
            f"[[Chantiers/{project}-{theme}|{chapter}]]",
            "",
            *(line for _, _, line in timeline),
            "",
        ]
        if action := case.get("action"):
            evidence = evidence_for(action, sources)
            evidence_ids.update(action["refs"])
            line = action_line(action, evidence, case_title)
            if action["status"] in ("terminée", "annulée"):
                finished_actions.append(line)
            else:
                open_actions.append(line)

    latest_review = max((sources[ref]["date"] for ref in evidence_ids), default="")
    signals = new_signals(facts, eligible, watermark, evidence_ids)
    latest = max((row["date"] for row, _ in signals), default=latest_review)
    lines = [
        "---",
        f"projet: {json.dumps(project)}",
        'type: "suivi"',
        f"dernière_source: {max(latest, latest_review)[:10]}",
        "---",
        "",
        f"# État courant et engagements · {title}",
        "",
        f"[[Projets/{project}|Vue d’ensemble]]",
        "",
        (
            f"Les dernières sources relues sont datées du {latest_review[:10]}. "
            "Une action ancienne sans clôture reste à confirmer."
        ),
        "",
        "## Suites et engagements",
        "",
        *(open_actions or ["Aucune action ouverte consignée dans cette vue."]),
        "",
        "## Décisions et derniers états documentés",
        "",
        *decisions,
        "",
    ]
    if finished_actions:
        lines += ["## Actions closes", "", *finished_actions, ""]
    lines += ["## Changements à relire", ""]
    if not signals:
        lines += ["Aucun nouveau signal admissible depuis la fenêtre relue.", ""]
    for row, label in signals[:10]:
        lines.append(
            f"- **{label}** · {row['summary']} ({refs_label([row])}) "
            f"· [[Fiches/{row['id']}|Fiche]]"
        )
    if len(signals) > 10:
        lines.append(
            f"{len(signals) - 10} autres signaux sont consultables dans les fiches."
        )
    lines += ["", "## Historique par sujet", "", *sections]
    return "\n".join(lines) + "\n", {
        "sujets": len(seen_ids),
        "actions_ouvertes": len(open_actions),
        "actions_closes": len(finished_actions),
        "changements_à_relire": len(signals),
    }
