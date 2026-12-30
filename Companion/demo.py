#!/usr/bin/env python3
"""Crée des données fictives pour essayer Ari sans toucher aux vraies."""
import datetime as dt
import json
import subprocess
import sys
import uuid
from pathlib import Path

home = Path(sys.argv[1])
root = home / "Memo"
if root.exists():
    sys.exit(f"{root} existe déjà.")
root.mkdir(parents=True, mode=0o700)
now = dt.datetime.now()


def key():
    return str(uuid.uuid4()).upper()


def when(days=0, hour=12, minute=0):
    day = (now + dt.timedelta(days=days)).replace(hour=hour, minute=minute, second=0, microsecond=0)
    return day.timestamp() - 978307200


def write(name, value):
    (root / name).write_text(json.dumps(value, ensure_ascii=False, indent=2))


def task(name, days=None, hour=None, space=None, **extra):
    timed = hour is not None
    due = {"due": 64092211200.0, "noDate": True} if days is None else {
        "due": when(days, hour) if timed else when(days, 23, 59), "allDay": not timed}
    return {"id": key(), "name": name, "done": False, "lead": 0 if timed else -1,
            "space": space, "notes": "", **due, **extra}


def entry(kind, title, body="", space="", **extra):
    return {"id": key(), "kind": kind, "title": title, "body": body, "space": space,
            "status": "À transmettre", "date": when(-1), "result": "", "excerpt": "", **extra}


def take(title, days, hour, lines, summary, space="", items=(), meeting=False, people=()):
    ident = key()
    folder = root / ident
    folder.mkdir(mode=0o700)
    voice = folder / "voix.aiff"
    subprocess.run(["say", "-v", "Thomas", "-o", voice, " ".join(lines)], check=True)
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", voice, folder / "Micro.m4a"], check=True)
    voice.unlink()
    text = "\n".join(f"[00:00:{i * 6:02d}] {line}" for i, line in enumerate(lines))
    note = {"id": ident, "created": when(days, hour, 20), "title": title, "project": space,
            "audio": "Micro.m4a", "transcript": text if summary else "", "summary": summary,
            "markers": [], "meeting": meeting, "nature": "work" if meeting else "notes", "people": list(people)}
    if summary:
        note["analysis"] = {"title": title, "failed": False, "items": [
            {"id": key(), "state": "pending", "detail": "", "format": "", "project": space,
             "timed": False, **item} for item in items]}
    (folder / "Note.json").write_text(json.dumps(note, ensure_ascii=False))
    return ident


write("Projects.json", [
    {"id": key(), "name": name, "color": color, "aliases": "", "about": about}
    for name, color, about in [
        ("Studio", "bleu", "site et clients du studio"),
        ("Podcast", "violet", "épisodes, invités et montage"),
        ("Personnel", "vert", "")]])

camille, moi, nora = key(), key(), key()
point = take("Point client avec Camille", -1, 15, [
    "On valide la page d'accueil avec la nouvelle photo.",
    "Camille envoie les textes vendredi matin.",
    "Je dois préparer le devis pour la boutique avant lundi.",
    "Une idée de vidéo : montrer les coulisses de la refonte."],
    "**Décisions**\n- La page d'accueil est validée avec la nouvelle photo.\n"
    "**À suivre**\n- Camille envoie les textes vendredi matin.\n- Préparer le devis de la boutique avant lundi.",
    "Studio", meeting=True, people=[camille])
note = take("Idées pour l'épisode 12", 0, 8, [
    "Pour l'épisode douze, il faut que j'appelle Nora demain à quinze heures.",
    "On pourrait faire un article sur le matériel du studio.",
    "Penser aussi à réserver la salle."],
    "- Appeler Nora demain à 15 h.\n- Article possible sur le matériel.\n- Réserver la salle.",
    "Podcast", items=[
        {"kind": "task", "title": "Appeler Nora pour l'épisode 12", "due": when(1, 15), "timed": True, "start": 0},
        {"kind": "task", "title": "Réserver la salle d'enregistrement", "start": 12},
        {"kind": "idea", "title": "Article sur le matériel du studio", "format": "Article", "start": 6}])
take("Note vocale", 0, 9, ["Un essai."], "")

write("Tasks.json", [
    task("Envoyer le devis de la boutique", 0, 16, "Studio", priority=True, source=point),
    task("Relire le script de l'épisode 11", 0, space="Podcast", steps=["Introduction", "Questions", "Conclusion"], checked=[0]),
    task("Prendre rendez-vous chez le dentiste", 0, space="Personnel"),
    task("Mettre à jour les photos du site", 1, space="Studio"),
    task("Répondre à l'invitation de Nora", 1, 10, "Podcast"),
    task("Comparer deux micros", space="Podcast"),
    task("Publier l'épisode 10", -1, space="Podcast", done=True, finished=when(-1, 18))])
write("Aris.json", [
    entry("Idée", "Les coulisses de la refonte", "Trois minutes, avant et après.", "Studio", format="Vidéo", highlight="Idée", source=point, start=18),
    entry("Idée", "Dix leçons après dix épisodes", "Une leçon par paragraphe.", "Podcast", format="Article", highlight="Idée"),
    entry("Idée", "La page d'accueil est validée", "", "Studio", highlight="Décision", source=point, start=0),
    entry("Personne", "Camille Durand", "Cliente du studio, préfère les appels du matin.", "Studio",
          id=camille, mentions=[{"date": when(-1, 15), "text": "Envoie les textes vendredi matin", "take": point}]),
    entry("Personne", "Nora Petit", "Invitée de l'épisode 12.", "Podcast", id=nora),
    entry("Personne", "Alex Martin", "", "", id=moi, me=True),
    entry("Mission Dot", "Comparer trois outils de montage", "Prix, export et sous-titres.", "Podcast", status="En cours",
          log=[{"date": when(0, 9), "text": "Deux outils comparés, le troisième est en cours"}])])
print(root)
