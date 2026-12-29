import unittest
from types import SimpleNamespace
from unittest.mock import patch
from comm.nora_telegram import TelegramBot


class LocalTelegram(unittest.TestCase):
    def test_config_ids(self):
        import os
        import runpy
        from pathlib import Path
        for name in ("config.py", "config.example.py"):
            with self.subTest(name=name), patch.dict(os.environ, {
                "TELEGRAM_OWNER_ID": "42", "TELEGRAM_ALLOWED_IDS": "4 2, 45 ,name,²"
            }, clear=True):
                config = runpy.run_path(str(Path(__file__).parents[1] / "core" / name))
                self.assertEqual(config["TELEGRAM_OWNER_ID"], 42)
                self.assertEqual(config["TELEGRAM_ALLOWED_IDS"], [45])

    def test_owner(self):
        def message(sender, chat):
            return SimpleNamespace(from_user=SimpleNamespace(id=sender), chat_id=chat)

        with patch("comm.nora_telegram.CHAT_WHITELIST", []):
            bot = TelegramBot("fixture", allowed_ids=[], owner_id=42)
            self.assertFalse(bot._authorized(message(42, 42)))
            bot = TelegramBot("fixture", allowed_ids=[42, 45], owner_id=42)
            self.assertFalse(bot._authorized(message(45, 45)))
            self.assertFalse(bot._authorized(message(42, -7)))
            self.assertFalse(bot._authorized(message(45, 42)))
            self.assertTrue(bot._authorized(message(42, 42)))
            for _ in range(30):
                self.assertTrue(bot._allow_command())
            self.assertFalse(bot._allow_command())
