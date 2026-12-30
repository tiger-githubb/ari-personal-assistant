"""Les vrais projets de la mémoire, sans les dossiers de passage."""

import collections
import json
import math
import re

from . import sources
from .consolidate import words

# Dossiers créés par un outil ou sous-dossiers d'un projet : jamais proposés.
PASSING = re.compile(
    r"^(?:general|scratch|agent|local|tmp|temp|test|hello|bonjour|salut|tu|\d{4})(?:-|$)|-[0-9a-f]{6,}$"
)
FOLDERS = words(
    "src web app api ui lib libs auth ios android assets images components migrations pages docs debug "
    "worker workers server client front back frontend backend implementation outils scripts produit audit "
    "recette editorial organizations invitations illustrations maquette accueil rapport apres captures "
    "finition working folder nouveau new v1 v2 v3 public share links base budget"
)
COMMON = words(
    "projet site page pages application utilisateur utilisateurs demande agent claude codex chatgpt version code "
    "fichier fichiers test tests verification ajout correction choix mise jour nouveau nouvelle gestion avec "
    "sans pour dans entre apres avant tous toutes deux trois affichage creation utilisation validation "
    "ajouter creer retirer aucun aucune ligne sont etat main liste formulaire accueil "
    "suppression modification configuration fonctionnement amelioration branche git github commit"
)


def passing(project):
    return bool(PASSING.search(project)) or words(project) <= FOLDERS


def listing(root, cfg, db):
    """Du plus actif au moins actif, avec les mots qui distinguent chaque projet."""
    rows = {}
    for row in db.execute(
        "SELECT source,project,conversation,substr(date,1,10) AS day FROM messages WHERE role='user'"
        " GROUP BY 1,2,3,4"
    ):
        project = row["project"]
        if passing(project) or sources.excluded(
            cfg, row["source"], project, row["conversation"]
        ):
            continue
        rows.setdefault(project, set()).add(row["day"] or "")

    counts = {}
    for row in db.execute(
        "SELECT DISTINCT c.id,c.project,c.topic FROM cards c JOIN active_facts f ON f.card=c.id"
    ):
        if row["project"] in rows:
            counts.setdefault(row["project"], collections.Counter()).update(
                word for word in words(row["topic"].replace("’", "'")) if len(word) > 3
            )
    spread = collections.Counter(word for terms in counts.values() for word in terms)

    plans = {}
    for path in (root / "taxonomies").glob("*.json"):
        try:
            plan = json.loads(path.read_text())
            plans[plan["project"]] = plan
        except (OSError, ValueError, KeyError, TypeError):
            continue

    result = []
    for project, days in rows.items():
        days.discard("")
        terms = counts.get(project, {})
        weight = {
            word: n * math.log(1 + len(counts) / spread[word])
            for word, n in terms.items()
            if word not in COMMON and word not in words(project)
            and (n > 1 or len(terms) < 60)
        }
        plan = plans.get(project, {})
        name = plan.get("title") or project.replace("-", " ").capitalize()
        result.append(
            {
                "id": project,
                "nom": name,
                "entendu": [a for a in plan.get("aliases", []) if a != name.lower()],
                "jours": len(days),
                "dernier": max(days, default=""),
                "mots": sorted(weight, key=lambda w: (-weight[w], w))[:30],
            }
        )
    return sorted(result, key=lambda p: (-p["jours"], p["nom"]))
