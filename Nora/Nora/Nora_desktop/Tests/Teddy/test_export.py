from pathlib import Path
import runpy
import unittest

class TeddyExport(unittest.TestCase):
    def test_isolated_clips_and_geometry(self):
        script = Path(__file__).resolve().parents[2] / "Tools/ChibiBear/verify_export.py"
        runpy.run_path(str(script))
