"""Общие фикстуры для тестов Норы.

Запуск:  .venv/bin/python -m pytest tests/ -v
"""

import sys
from pathlib import Path

# Корень проекта в sys.path, чтобы импорты core/, ai/, tasks/ работали
ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import pytest

from core.nora_brain import Brain
from core.nora_nlu import NLU
from core.nora_executor import Executor
from tasks.nora_reminders import ReminderSystem


@pytest.fixture
def brain(tmp_path):
    """Мозг с файлом во временной папке (не трогаем настоящий brain.json)."""
    return Brain(brain_file=str(tmp_path / "brain.json"), max_items=10)


@pytest.fixture
def nlu(brain):
    return NLU(brain)


@pytest.fixture
def executor(brain):
    return Executor(brain)


@pytest.fixture
def reminders(tmp_path):
    return ReminderSystem(str(tmp_path / "reminders.json"))
