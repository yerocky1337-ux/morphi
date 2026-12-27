"""Nora News — RSS-читалка новостей."""

import logging
import re

log = logging.getLogger(__name__)

FEEDS = {
    "технологии": "https://habr.com/ru/rss/news/",
    "мир": "https://news.google.com/rss?hl=ru&gl=RU&ceid=RU:ru",
    "спорт": "https://www.championat.com/rss/news/",
    "наука": "https://nauka.tass.ru/rss/v2.xml",
    "главные": "https://lenta.ru/rss",
}


class NewsReader:
    def __init__(self):
        self._cache = {}
        self._cache_time = 0

    def fetch(self, feed_key: str = "главные", limit: int = 5) -> list[dict]:
        import time
        now = time.time()
        if self._cache and now - self._cache_time < 300 and feed_key in self._cache:
            return self._cache[feed_key]

        url = FEEDS.get(feed_key)
        if not url:
            return []

        try:
            import feedparser
            feed = feedparser.parse(url)
            items = []
            for entry in feed.entries[:limit]:
                items.append({
                    "title": entry.get("title", ""),
                    "link": entry.get("link", ""),
                    "published": entry.get("published", ""),
                })
            self._cache[feed_key] = items
            self._cache_time = now
            return items
        except ImportError:
            log.warning("feedparser не установлен: pip install feedparser")
            return []
        except Exception as exc:
            log.warning("RSS error: %s", exc)
            return []

    def format_news(self, feed_key: str = "главные", limit: int = 5) -> str:
        items = self.fetch(feed_key, limit)
        if not items:
            return f"Новости по теме «{feed_key}» недоступны."

        feed_name = feed_key.capitalize()
        lines = [f"📰 Новости ({feed_name}):", ""]
        for i, item in enumerate(items, 1):
            title = item["title"]
            title = re.sub(r'<[^>]+>', '', title)
            lines.append(f"  {i}. {title}")
        return "\n".join(lines)

    def list_feeds(self) -> str:
        return "Доступные темы: " + ", ".join(FEEDS.keys())
