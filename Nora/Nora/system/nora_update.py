"""Nora Update — самообновление через git."""

import logging
import subprocess
import sys
from pathlib import Path

log = logging.getLogger(__name__)

PROJECT_DIR = Path(__file__).parent


class SelfUpdate:
    def __init__(self):
        self.git_available = self._check_git()

    def _check_git(self) -> bool:
        try:
            subprocess.run(["git", "--version"], capture_output=True, timeout=5)
            return True
        except Exception:
            return False

    def update(self) -> str:
        """git pull + pip install + перезапуск."""
        if not self.git_available:
            return "Git не найден на системе. Установите git или обновитесь вручную."

        messages = []
        try:
            result = subprocess.run(["git", "pull"], cwd=str(PROJECT_DIR),
                                    capture_output=True, text=True, timeout=60)
            messages.append(result.stdout.strip()[:300])
            if result.returncode != 0:
                messages.append(result.stderr.strip()[:200])
                return "\n".join(messages)
        except Exception as exc:
            return f"Ошибка git pull: {exc}"

        try:
            result = subprocess.run([sys.executable, "-m", "pip", "install", "-r", "requirements.txt"],
                                    cwd=str(PROJECT_DIR), capture_output=True, text=True, timeout=120)
            messages.append("Зависимости обновлены.")
        except Exception as exc:
            messages.append(f"pip: {exc}")

        return "\n".join(messages)

    def status(self) -> str:
        if not self.git_available:
            return "Git не найден."
        try:
            result = subprocess.run(["git", "log", "-1", "--oneline"], cwd=str(PROJECT_DIR),
                                    capture_output=True, text=True, timeout=10)
            return f"Текущая версия: {result.stdout.strip()}"
        except Exception as exc:
            return f"Ошибка: {exc}"
