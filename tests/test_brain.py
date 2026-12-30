"""Garde-fous du moteur de mémoire."""
import tempfile
import unittest
from pathlib import Path

from brain import install
from brain.core import PRIVATE, SECRET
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
