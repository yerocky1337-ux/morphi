import importlib.util
from pathlib import Path
import sys
from types import ModuleType
import unittest
from unittest.mock import patch


server = Path(__file__).resolve().parents[2] / "Resources/nora_tts_server.py"
spec = importlib.util.spec_from_file_location("nora_tts_server", server)
tts = importlib.util.module_from_spec(spec)

torch = ModuleType("torch")
torch.nn = ModuleType("torch.nn")
torch.nn.functional = ModuleType("torch.nn.functional")
torch.inference_mode = lambda: lambda method: method
with patch.dict(sys.modules, {
    "numpy": ModuleType("numpy"),
    "torch": torch,
    "torch.nn": torch.nn,
    "torch.nn.functional": torch.nn.functional,
}):
    spec.loader.exec_module(tts)


class SpeechTextTests(unittest.TestCase):
    def test_stresses_are_not_read_as_math(self):
        text = "Н+ора звон+ит. Один плюс один: 1+1."
        self.assertEqual(tts.speakable(text), "Н+ора звон+ит. Один плюс один: один плюс один.")
        self.assertEqual(tts.plain("Н+ора звон+ит."), "Нора звонит.")

    def test_paragraphs_and_words_stay_intact(self):
        self.assertEqual(list(tts.chunks("Длинное предложение.\n\nНовая строка.", limit=15)),
                         [("Длинное", 0.15), ("предложение.", 0.32), ("Новая строка.", 0.32)])
