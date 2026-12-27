"""Nora Notes — голосовые заметки.

«Нора, запиши идею: купить молоко и позвонить Ивану»
«что я записывал вчера»
«найди в заметках про молоко»
«удали заметку про молоко»
"""

import json
import logging
import re
import time
from datetime import datetime
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)

NOTES_FILE = "notes.json"


class NotesSystem:
    def __init__(self):
        self.notes: list[dict] = []
        self._load()

    def _load(self):
        p = Path(NOTES_FILE)
        if p.exists():
            try:
                self.notes = json.loads(p.read_text())
            except Exception:
                self.notes = []

    def save(self):
        Path(NOTES_FILE).write_text(json.dumps(self.notes, ensure_ascii=False, indent=2))

    def add(self, text: str, category: str = "general") -> dict:
        note = {
            "id": f"note-{int(time.time())}-{len(self.notes)}",
            "text": text,
            "category": category,
            "created": datetime.now().isoformat(),
            "ts": time.time(),
        }
        self.notes.insert(0, note)
        self.save()
        return note

    def search(self, query: str) -> list[dict]:
        q = query.lower()
        return [n for n in self.notes if q in n["text"].lower()]

    def get_before(self, days: int = 1) -> list[dict]:
        cutoff = time.time() - days * 86400
        return [n for n in self.notes if n["ts"] >= cutoff]

    def remove_by_query(self, query: str) -> int:
        q = query.lower()
        before = len(self.notes)
        self.notes = [n for n in self.notes if q not in n["text"].lower()]
        removed = before - len(self.notes)
        if removed:
            self.save()
        return removed

    def list_all(self, limit: int = 20) -> str:
        if not self.notes:
            return "Заметок пока нет."
        lines = ["📝 Заметки:"]
        for n in self.notes[:limit]:
            date = datetime.fromtimestamp(n["ts"]).strftime("%d.%m %H:%M")
            cat = n.get("category", "general")
            lines.append(f"  • [{cat}] {n['text']} ({date})")
        return "\n".join(lines)

    # ─── Парсинг из NLU-команды ─────────────────────────────

    def add_from_command(self, text: str) -> Optional[dict]:
        """Разбирает «запиши ... : текст» или «запиши идею: ...»"""
        category = "general"
        cat_names = {"идею": "idea", "напоминание": "reminder", "задачу": "task",
                     "мысль": "thought", "заметку": "note"}

        # Убираем префикс
        cleaned = re.sub(r"^(?:запиши|записать|записывай)\s*(?:идею|напоминание|задачу|мысль|заметку)?\s*:?\s*",
                         "", text, flags=re.IGNORECASE).strip()
        if not cleaned or len(cleaned) < 3:
            return None

        # Определяем категорию
        cat_match = re.search(r"запис(?:и|ать|ывай)?\s+(идею|напоминание|задачу|мысль|заметку)",
                              text.lower())
        if cat_match and cat_match.group(1):
            category = cat_names.get(cat_match.group(1), "general")

        return self.add(cleaned, category)
