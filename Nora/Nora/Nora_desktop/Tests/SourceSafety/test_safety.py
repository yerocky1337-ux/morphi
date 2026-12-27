"""Prevent accidental reintroduction of unconditional casts and forced tries."""
from pathlib import Path
import re
import unittest

class SourceSafety(unittest.TestCase):
    def test_no_forced_try_or_cast(self):
        found = []
        for source in sorted(Path(__file__).resolve().parents[2].joinpath("Sources").glob("*.swift")):
            for number, line in enumerate(source.read_text().splitlines(), 1):
                if re.search(r"\b(?:try|as)!(?=\s)", line.split("//")[0]):
                    found.append(f"{source.name}:{number}")
        self.assertEqual(found, [])
