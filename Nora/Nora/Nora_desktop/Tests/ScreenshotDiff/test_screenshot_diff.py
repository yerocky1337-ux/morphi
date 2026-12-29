import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "Tools/screenshot-diff.py"


def png(row, width=2, kind=6):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    header = struct.pack(">IIBBBBB", width, 1, 8, kind, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(bytes(row))) + chunk(b"IEND", b""))


class ScreenshotDiff(unittest.TestCase):
    def check(self, actual, status, *args):
        with tempfile.TemporaryDirectory() as directory:
            a, b = Path(directory) / "a.png", Path(directory) / "b.png"
            a.write_bytes(png([0, 1, 2, 3, 255, 4, 5, 6, 255]))
            b.write_bytes(actual)
            result = subprocess.run([sys.executable, SCRIPT, a, b, *args], capture_output=True, text=True)
            self.assertEqual(result.returncode, status, result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            return result.stdout

    def test_sub_filter_rgb(self):
        self.check(png([1, 1, 2, 3, 3, 3, 3], kind=2), 0)

    def test_thresholds(self):
        other = png([0, 1, 2, 3, 255, 4, 5, 6, 250])
        self.assertIn("diff=1/2", self.check(other, 1))
        self.check(other, 0, "--tolerance", "5")
        self.check(other, 1, "--tolerance", "4")
        self.check(other, 0, "--max-diff-ratio", "0.5")

    def test_invalid(self):
        self.check(png([0, 1, 2, 3, 255], width=1), 1)
        self.check(b"bad", 1)
        self.check(png([0] * 9)[:-1], 1)
