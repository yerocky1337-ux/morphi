import os
import subprocess
import tempfile
import unittest


class SecurityAuditTests(unittest.TestCase):
    def test_audit_script_generates_report(self):
        desktop_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        script = os.path.join(desktop_dir, "Tools", "audit-release-security.sh")
        self.assertTrue(os.path.isfile(script), "audit-release-security.sh must exist")

        with tempfile.TemporaryDirectory() as tmp:
            out_path = os.path.join(tmp, "report.md")
            result = subprocess.run(
                ["bash", script, out_path],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, f"Script failed: {result.stderr}")
            self.assertTrue(os.path.isfile(out_path))
            with open(out_path, "r", encoding="utf-8") as f:
                content = f.read()
            self.assertIn("Security & Entitlements Audit Report (S10)", content)
            self.assertIn("Privacy Usage Descriptions", content)
            self.assertIn("Widget Entitlements", content)
            self.assertIn("Sparkle:", content)


if __name__ == "__main__":
    unittest.main()
