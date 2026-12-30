"""La commande aris : lecture directe, écriture confiée à l'app."""
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / "Companion/memo"


class ArisCLI(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.memo = self.home / "Memo"
        self.memo.mkdir()

    def run_cli(self, *args):
        return subprocess.run([sys.executable, CLI, *args], check=False, capture_output=True, text=True, timeout=30,
                              env={**os.environ, "ARIS_HOME": str(self.home)})

    def test_empty_install(self):
        self.assertEqual(json.loads(self.run_cli("list").stdout), [])
        self.assertIn("aujourdhui", json.loads(self.run_cli("jour").stdout))
        self.assertTrue(json.loads(self.run_cli("projets").stdout))

    def test_notes_stay_closed_by_default(self):
        self.assertNotEqual(self.run_cli("notes").returncode, 0)

    def test_bad_input_is_rejected(self):
        self.assertNotEqual(self.run_cli("add", "Test", "--at", "demain").returncode, 0)
        self.assertNotEqual(self.run_cli("done", "pas-un-identifiant").returncode, 0)
        self.assertFalse(list(self.memo.glob("Ordres/*.json")))

    def test_add_leaves_an_order(self):
        seen = []

        def app():
            limit = time.time() + 10
            while time.time() < limit and not seen:
                for path in (self.memo / "Ordres").glob("*.json"):
                    seen.append(json.loads(path.read_text()))
                time.sleep(0.02)

        watcher = threading.Thread(target=app)
        watcher.start()
        self.run_cli("add", "Appeler Camille", "--at", "2030-01-15T09:00")
        watcher.join()
        self.assertIn("Appeler Camille", json.dumps(seen, ensure_ascii=False))


if __name__ == "__main__":
    unittest.main()
