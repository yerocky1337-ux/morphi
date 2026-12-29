import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "Tools/perf-budget.py"
LIMITS = json.loads(SCRIPT.with_suffix(".json").read_text())


class PerfBudget(unittest.TestCase):
    def check(self, values, status, budget=None):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "metrics.json"
            path.write_text(values if isinstance(values, str) else json.dumps(values))
            command = [sys.executable, SCRIPT, path]
            if budget is not None:
                other = path.with_name("limits.json")
                other.write_text(json.dumps(budget))
                command.extend(["--budget", other])
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            return result.stdout

    def test_inclusive(self):
        self.check(LIMITS, 0)
        self.check({key: value / 2 for key, value in LIMITS.items()}, 0)

    def test_each_overrun(self):
        for key, limit in LIMITS.items():
            with self.subTest(key=key):
                self.assertIn("FAIL " + key, self.check({**LIMITS, key: limit + 0.1}, 1))

    def test_invalid(self):
        for value in (True, -1, "1", None, float("nan"), float("inf")):
            self.check(dict(LIMITS, append_ms=value), 1)
        self.check({}, 1)
        self.check("{", 1)
        self.check(LIMITS, 1, {})
        self.check(LIMITS, 1, dict(LIMITS, update_ms=0))
