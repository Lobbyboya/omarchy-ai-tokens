import io
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import collect_tokens as ct


class Limits(unittest.TestCase):
    def test_shared_read_budget(self):
        budget = ct.RefreshBudget()
        budget.remaining = 4
        self.assertEqual(budget.read(io.BytesIO(b"123"), 10), b"123")
        with self.assertRaises(SystemExit):
            budget.read(io.BytesIO(b"45"), 10, line=True)

    def test_unterminated_line(self):
        stream = io.BytesIO(b"x" * 1000000)
        with self.assertRaises(SystemExit):
            ct.RefreshBudget().read(stream, 100, line=True)
        self.assertEqual(stream.tell(), 101)

    def test_unmatched_entries_count(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "ignored").touch()
            budget = ct.RefreshBudget()
            budget.entries = 0
            with self.assertRaises(SystemExit):
                list(budget.paths(tmp, "*.json"))

    def test_no_partial_output(self):
        out = io.StringIO()
        with redirect_stdout(out), self.assertRaises(SystemExit):
            ct.write_payload({"name": "a" * ct.MAX_OUTPUT})
        self.assertEqual(out.getvalue(), "")

    def test_thread_limit(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / ".codex").mkdir()
            db = sqlite3.connect(home / ".codex/state_5.sqlite")
            db.executescript("CREATE TABLE threads(created_at, updated_at, tokens_used);"
                             "INSERT INTO threads VALUES (1,2,3),(2,3,4);")
            db.close()
            with patch.multiple(ct, HOME=home, CACHE_DIR=home, MAX_ROWS=1):
                with self.assertRaises(SystemExit):
                    ct.enrich_codex({})
