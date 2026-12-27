"""Nora Shopping — список покупок."""

import json
import logging
import re
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

SHOPPING_FILE = "shopping_list.json"


class ShoppingList:
    def __init__(self):
        self.items: list[dict] = []
        self._load()

    def _load(self):
        p = Path(SHOPPING_FILE)
        if p.exists():
            try:
                self.items = json.loads(p.read_text())
            except Exception:
                self.items = []

    def save(self):
        Path(SHOPPING_FILE).write_text(json.dumps(self.items, ensure_ascii=False, indent=2))

    def add(self, text: str, category: str = "general") -> str:
        item = {"text": text, "category": category, "done": False,
                "created": datetime.now().isoformat()}
        self.items.append(item)
        self.save()
        return f"Добавил «{text}» в список покупок."

    def remove(self, query: str) -> str:
        q = query.lower()
        before = len(self.items)
        self.items = [i for i in self.items if q not in i["text"].lower()]
        removed = before - len(self.items)
        if removed:
            self.save()
        return f"Удалено {removed} позиций." if removed else "Ничего не нашёл."

    def toggle_done(self, query: str) -> str:
        q = query.lower()
        for i in self.items:
            if q in i["text"].lower():
                i["done"] = not i["done"]
                self.save()
                status = "✅" if i["done"] else "⬜"
                return f"{status} {i['text']}"
        return "Ничего не нашёл."

    def list_all(self) -> str:
        if not self.items:
            return "Список покупок пуст."
        categories = {}
        for i in self.items:
            cat = i.get("category", "general")
            if cat not in categories:
                categories[cat] = []
            status = "✅" if i.get("done") else "⬜"
            categories[cat].append(f"  {status} {i['text']}")
        lines = ["🛒 Список покупок:"]
        for cat, items in categories.items():
            lines.append(f" [{cat}]")
            lines.extend(items)
        return "\n".join(lines)

    def add_from_nlu(self, text: str) -> str:
        t = text.lower()
        t = re.sub(r"^(добавь|добавить|купи|купить|нужно купить)\s+", "", t, flags=re.IGNORECASE)
        t = re.sub(r"\s+(в список покупок|в список|в магазин)", "", t, flags=re.IGNORECASE)
        t = re.sub(r"\s+покупок|\s+покупки", "", t, flags=re.IGNORECASE)
        t = re.sub(r"^\s*:?\s*", "", t)
        if not t.strip():
            return "Что добавить?"
        return self.add(t.strip().capitalize())
