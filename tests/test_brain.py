"""Garde-fous du moteur de mémoire."""
import contextlib
import tempfile
import unittest
from pathlib import Path

from brain import install, projects
from brain.core import PRIVATE, SECRET, connect
from brain.sources import CANDIDATE, project_name


class Defaults(unittest.TestCase):
    def test_new_install_is_neutral(self):
        with tempfile.TemporaryDirectory() as folder:
            cfg = install.default_config(Path(folder))
            self.assertEqual(cfg["project_aliases"], {})
            self.assertTrue(cfg["vault"].startswith(folder))

    def test_aliases_group_folders(self):
        cfg = {"project_aliases": {"studio": ["studio*", "*studio-site*"]}}
        self.assertEqual(project_name(cfg, "/tmp/studio-app"), "studio")
        self.assertEqual(project_name(cfg, "/tmp/autre"), "autre")


class Projects(unittest.TestCase):
    def test_passing_folders_are_left_out(self):
        for name in ("src", "agent-aeb138b4d478d7bd3", "scratch-2026-10-14-6d7611", "zen-darwin-60d5d0", "hello"):
            self.assertTrue(projects.passing(name), name)
        for name in ("studio", "open-carte", "agents-blog", "site-camille"):
            self.assertFalse(projects.passing(name), name)

    def test_listing_ranks_and_describes(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            with contextlib.closing(connect(root)) as db, db:
                for i, (name, day) in enumerate([("studio", "01"), ("studio", "02"), ("carte", "03"), ("src", "04")]):
                    db.execute(
                        "INSERT INTO messages(source,conversation,mid,date,role,project,body,revision)"
                        " VALUES ('codex',?,?,?,'user',?,'texte','')",
                        (str(i), str(i), f"2030-01-{day}T10:00:00", name),
                    )
                db.execute("INSERT INTO jobs(id,seq,part,excerpt) VALUES (1,1,0,'')")
                db.execute("INSERT INTO cards(id,project,topic,kind) VALUES ('a','studio','Tarif des affiches','fait')")
                db.execute("INSERT INTO facts VALUES ('a',1,'proposé','résumé',0)")
                found = projects.listing(root, install.default_config(root), db)
        self.assertEqual([p["id"] for p in found], ["studio", "carte"])
        self.assertEqual((found[0]["jours"], found[0]["dernier"]), (2, "2030-01-02"))
        self.assertIn("affiches", found[0]["mots"])


class Filters(unittest.TestCase):
    def test_secrets_are_not_analysed(self):
        self.assertTrue(SECRET.search("password: motdepasse-long"))
        self.assertTrue(SECRET.search("écris à camille@example.com"))
        self.assertFalse(SECRET.search("On garde la page d'accueil."))
        self.assertTrue(PRIVATE.search("NE PAS MÉMORISER"))

    def test_decisions_are_candidates(self):
        self.assertTrue(CANDIDATE.search("On part sur la version bleue"))
        self.assertFalse(CANDIDATE.search("Bonjour"))


if __name__ == "__main__":
    unittest.main()
