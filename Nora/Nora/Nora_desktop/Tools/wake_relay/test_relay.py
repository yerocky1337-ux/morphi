import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import maclink
import relay
import settings as settings_module


class Clock:
    def __init__(self, start=100.0):
        self.value = start

    def __call__(self):
        return self.value

    def sleep(self, seconds):
        self.value += seconds


def make_settings(**overrides):
    values = dict(token="123456:" + "a" * 30, owner_id=42, mac="00:11:22:aa:bb:cc",
                  broadcast="192.168.1.255", host="mac.local", ssh_user="nora",
                  wake_timeout=4, ping_timeout=1,
                  limits={"wake": 30, "power": 10, "screenshot": 5, "run": 2})
    values.update(overrides)
    return settings_module.Settings(**values)


def message(text, date=1000, user=42):
    return {"chat": {"type": "private", "id": user}, "from": {"id": user}, "text": text, "date": date}


def callback(data, user=42, chat=42):
    return {"message": {"chat": {"type": "private", "id": chat}},
            "from": {"id": user}, "data": data}


class RelayTests(unittest.TestCase):
    def bot(self, **fakes):
        values = {"wake": lambda *a: None, "ping": lambda *a: True,
                  "status_reader": lambda s: ({}, ""), "power_runner": lambda s, a: (True, ""),
                  "run_runner": lambda s, a: ("ok", ""), "shot_reader": lambda s: (b"\xff\xd8\xffx", ""),
                  "notify": lambda text: None}
        values.update(fakes)
        return relay.WakeRelay(make_settings(), clock=Clock(), sleep=Clock().sleep,
                               now=lambda: 1000, **values) if False else self.build(values)

    def build(self, values, clock=None):
        clock = clock or Clock()
        return relay.WakeRelay(make_settings(), clock=clock, sleep=clock.sleep, now=lambda: 1000, **values)

    def test_packet_and_invalid_addresses(self):
        address = bytes.fromhex("001122aabbcc")
        self.assertEqual(relay.magic_packet("00:11:22:aa:bb:cc"), b"\xff" * 6 + address * 16)
        for invalid in ("00:11:22:aa:bb", "00:11:22:aa:bb:gg", "001122aabbcc"):
            with self.assertRaises(ValueError):
                relay.magic_packet(invalid)

    def test_only_configured_sender_in_private_chat(self):
        owner = {"chat": {"type": "private", "id": 42}, "from": {"id": 42}}
        self.assertTrue(relay.authorized(owner, 42))
        self.assertFalse(relay.authorized(owner, 43))
        owner["from"]["id"] = 43
        self.assertFalse(relay.authorized(owner, 42))
        owner["from"]["id"] = 42
        owner["chat"]["type"] = "group"
        self.assertFalse(relay.authorized(owner, 42))

    def test_wake_sends_packet_and_confirms_ping(self):
        notes, packets = [], []
        bot = self.bot(wake=lambda *a: packets.append(a), ping=lambda *a: True,
                       notify=notes.append)
        reply = bot.handle_message(message("/wake"))
        self.assertIn("проснулся", reply.text)
        self.assertEqual(packets[0][1:], ("192.168.1.255", 9))
        self.assertIn("Пакет отправлен", notes[0])
        self.assertIn("Пакет отправлен", notes[0])

    def test_wake_reports_timeout(self):
        clock = Clock()
        bot = self.build({"notify": lambda text: None, "ping": lambda *a: False,
                          "wake": lambda *a: None}, clock=clock)
        reply = bot.handle_message(message("/wake"))
        self.assertIn("не ответил", reply.text)
        self.assertGreaterEqual(clock.value, 104)

    def test_wake_cooldown_and_retry_after_send_error(self):
        clock = Clock()
        calls = []

        def wake(*args):
            calls.append(args)
            if len(calls) == 1:
                raise OSError("network")

        bot = self.build({"wake": wake, "ping": lambda *a: True, "notify": lambda text: None}, clock=clock)
        self.assertIn("Не удалось", bot.handle_message(message("/wake")).text)
        self.assertIn("проснулся", bot.handle_message(message("/wake")).text)
        self.assertIn("Слишком часто", bot.handle_message(message("/wake")).text)
        self.assertEqual(len(calls), 2)

    def test_status_online_and_offline(self):
        data = {
            "UPTIME": " 10:00 up 2 days, 3:00, 2 users, load averages: 1.0 1.0 1.0",
            "CPU": "12",
            "MEM": "System-wide memory free percentage: 40%",
            "BATT": "Now drawing from 'Battery Power'\n -InternalBattery-0\t80%; discharging;",
        }
        bot = self.bot(status_reader=lambda s: (data, ""))
        text = bot.handle_message(message("/status")).text
        for expected in ("Mac онлайн", "CPU: 12%", "RAM: 40%", "80%, разряжается", "нагрузка"):
            self.assertIn(expected, text)

        offline = self.bot(status_reader=lambda s: (None, "ssh refused"), ping=lambda *a: False)
        self.assertIn("офлайн", offline.handle_message(message("/status")).text)

        half = self.bot(status_reader=lambda s: (None, "ssh refused"), ping=lambda *a: True)
        self.assertIn("ping, но SSH", half.handle_message(message("/status")).text)

    def test_power_throttle_and_confirm(self):
        clock = Clock()
        ran = []
        bot = self.build({"power_runner": lambda s, a: (ran.append(a) or (True, "")),
                          "notify": lambda text: None}, clock=clock)
        self.assertIn("отправлена", bot.handle_message(message("/sleep")).text)
        self.assertIn("Слишком часто", bot.handle_message(message("/sleep")).text)
        asked = bot.handle_message(message("/shutdown"))
        self.assertIn("Подтвердите", asked.text)
        nonce = asked.markup["inline_keyboard"][0][0]["callback_data"].split(":", 1)[1]
        self.assertIn("отправлена", bot.handle_callback(callback(f"yes:{nonce}")).text)
        self.assertEqual(ran, ["sleep", "shutdown"])
        self.assertIn("устарело", bot.handle_callback(callback(f"yes:{nonce}")).text)

    def test_confirmation_expires_and_cancel(self):
        clock = Clock()
        bot = self.build({"notify": lambda text: None, "power_runner": lambda s, a: (True, "")}, clock=clock)
        asked = bot.handle_message(message("/restart"))
        nonce = asked.markup["inline_keyboard"][0][0]["callback_data"].split(":", 1)[1]
        clock.value += 61
        self.assertIn("истекло", bot.handle_callback(callback(f"yes:{nonce}")).text)

        asked = bot.handle_message(message("/shutdown"))
        nonce = asked.markup["inline_keyboard"][0][0]["callback_data"].split(":", 1)[1]
        self.assertIn("Отменено", bot.handle_callback(callback(f"no:{nonce}")).text)

    def test_callbacks_are_owner_only(self):
        bot = self.bot()
        self.assertIsNone(bot.handle_callback(callback("do:status", user=43)))
        self.assertIsNone(bot.handle_callback(callback("do:status", chat=43)))

    def test_menu_and_help_have_inline_buttons(self):
        bot = self.bot()
        self.assertIn("inline_keyboard", bot.handle_callback(callback("do:menu")).markup)
        self.assertIn("/wake", bot.handle_message(message("/help")).text)

    def test_run_uses_whitelist(self):
        seen = []
        bot = self.bot(run_runner=lambda s, alias: (seen.append(alias) or ("ok", "")))
        self.assertIn("`uptime`", bot.handle_message(message("/run uptime")).text)
        self.assertEqual(seen, ["uptime"])
        self.assertIn("белом списке", bot.handle_message(message("/run rm -rf /")).text)

    def test_screenshot_returns_photo(self):
        bot = self.bot()
        reply = bot.handle_message(message("/screenshot"))
        self.assertEqual(reply.photo, b"\xff\xd8\xffx")

    def test_stale_message_rejected(self):
        bot = self.bot()
        self.assertIn("устарел", bot.handle_message(message("/status", date=900)).text)
        self.assertIsNone(bot.handle_message(message("/status", user=43)))

    def test_battery_and_uptime_parsing(self):
        self.assertEqual(maclink.parse_battery("80%; discharging;"), "80%, разряжается")
        self.assertEqual(maclink.parse_battery("100%; charged;"), "100%, заряжен")
        self.assertIn("нагрузка", maclink.parse_uptime(
            " 10:00 up 2 days, 3:00, 2 users, load averages: 1.0 1.0 1.0"))


class SettingsTests(unittest.TestCase):
    def test_yaml_and_env_precedence(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / "config.yaml").write_text(
                "mac:\n  host: 10.0.0.2\n  ssh_user: nora\n  ssh_port: 2222\n"
                "wake:\n  mac: '00:11:22:33:44:55'\n  broadcast: 10.0.0.255\n"
                "run:\n  uptime: uptime\n  disk: df -h /\n", encoding="utf-8")
            (path / ".env").write_text(
                "NORA_BOT_TOKEN=123456:" + "a" * 30 + "\nNORA_OWNER_ID=7\nNORA_MAC_HOST=10.0.0.9\n",
                encoding="utf-8")
            loaded = settings_module.load(path / ".env", path / "config.yaml", environ={})
            self.assertEqual(loaded.owner_id, 7)
            self.assertEqual(loaded.host, "10.0.0.9")
            self.assertEqual(loaded.ssh_port, 2222)
            self.assertIn("disk", loaded.run)

    def test_legacy_env_names_and_validation(self):
        with tempfile.TemporaryDirectory() as folder:
            env = {"NORA_WAKE_BOT_TOKEN": "123456:" + "b" * 30, "NORA_WAKE_USER_ID": "42",
                   "NORA_WAKE_MAC": "00:11:22:aa:bb:cc", "NORA_WAKE_HOST": "mac.local"}
            loaded = settings_module.load(Path(folder) / "none", Path(folder) / "none", environ=env)
            self.assertEqual(loaded.owner_id, 42)
            self.assertEqual(loaded.host, "mac.local")
            bad = dict(env, NORA_WAKE_MAC="bad")
            with self.assertRaises(ValueError):
                settings_module.load(Path(folder) / "none", Path(folder) / "none", environ=bad)

    def test_yaml_rejects_deep_nesting(self):
        with self.assertRaises(ValueError):
            settings_module.parse_yaml("a:\n  b:\n    c: 1\n")


if __name__ == "__main__":
    unittest.main()
