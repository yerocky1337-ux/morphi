"""nora_web.py — ответы на произвольные вопросы через интернет.

Раньше свободный диалог вёл через ChatGPT и требовал ключ
OPENAI_API_KEY. Отсюда эта задача: Нора должна отвечать на любой
вопрос, выходя в интернет, но без облака и без ключей.

Как устроено. Вопрос не разбирается «по-разумному» — вместо этого он
ищется как текст в Википедии (сначала русской, затем английской),
и Нора отдаёт найденное и ссылку. Это честный поиск, а не
сочинение: если в Википедии ничего нет, Нора так и говорит и
даёт ссылку для ручного поиска, вместо того чтобы выдумывать.

Два важных ограничения, о которых стоит помнить:

* Ответ — это выдержка из найденной статьи, а не пересказ «своими
  словами». Умения рассуждать здесь нет, и Нора не делает вид,
  что она умеет.
* Википедия отвечает быстро и по-русски, но не по всем вопросам:
  свежие новости, цены, личные данные и то, чего нет в статьях,
  сюда не попадают. Для них Нора честно отправляет к поисковику.

Модуль ничего не знает про разговор и не пишет на диск: на вход
вопрос, на выходе ответ и ссылка.

Запуск отдельно:  python3 nora_web.py «кто такой Леонардо да Винчи»
"""

from __future__ import annotations

import json
import logging
import re
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

log = logging.getLogger("mini-nora.web")

# Википедия просит указать, кто запрашивает. Этот адрес — из
# описания проекта; подставьте свой, если запускаете публично.
USER_AGENT = ("MiniNora/2.0 (personal assistant; "
              "educational project) python-urllib")

API = "https://{lang}.wikipedia.org/w/api.php"
TIMEOUT = 9

# Кэш: (язык, запрос) → результат. Википедия не любит частых
# обращений и отвечает «429 Too Many Requests», а пользователь
# спрашивает одно и то же по многу раз.
_cache: dict[tuple[str, str], tuple[float, object]] = {}
CACHE_TTL = 600.0  # 10 минут


# ─── Вопрос → поисковый запрос ────────────────────────────────

# Слова, которые не помогают поиску, но привычны в вопросе.
# Порядок важен: длинные варианты убираем раньше коротких.
QUESTION_WORDS = [
    r"расскажи\s+(?:мне\s+)?про", r"расскажи\s+мне\s+о", r"расскажите\s+про",
    r"расскажи\s+о\s+том",
    r"что\s+такое", r"что\s+таков", r"что\s+значит", r"что\s+имеет\s+в\s+виду",
    r"кто\s+такой", r"кто\s+такая", r"кто\s+такие", r"кто\s+это",
    r"как\s+работает", r"как\s+устроен", r"как\s+устроена", r"как\s+делать",
    r"как\s+сделать", r"как\s+называется", r"как\s+и\s+где",
    r"где\s+находится", r"где\s+было\s+изобретено", r"откуда\s+пошло",
    r"почему\s+так", r"почему\s+не", r"зачем", r"отчего",
    r"в\s+чём\s+разница", r"в\s+чем\s+разница\s+между",
    r"сколько\s+стоит", r"какая\s+разница\s+между",
    r"дай\s+информацию\s+про", r"информация\s+про", r"поищи\s+в\s+интернете",
    r"найди\s+в\s+интернете", r"найди\s+информацию\s+про",
]

# Вежливость, которую тоже убираем
POLITE = (r"пожалуйста", r"спасибо", r"можешь\s+сказать", r"не\s+подскажешь")

LEAD_NOISE = re.compile(
    r"^(?:ну|эм|э|в|и|а|так|ок|окей|ладно|слушай|знаешь|привет|здрасте)\b[,\s]*",
    re.I)

WHITESPACE = re.compile(r"\s+")


def clean_question(text: str) -> str:
    """Превращает вопрос в поисковую фразу.

    «что такое такое-то» → «такое-то». Без этого Википедия ищет
    целиком фразу «что такое фотосинтез» и часто не находит ничего.
    """
    q = (text or "").strip().rstrip("?.!").strip()
    for pattern in QUESTION_WORDS:
        q = re.sub(pattern, " ", q, flags=re.I)
    for pattern in POLITE:
        q = re.sub(pattern, " ", q, flags=re.I)
    q = LEAD_NOISE.sub("", q)
    q = WHITESPACE.sub(" ", q).strip(" ,")
    return q


def looks_like_question(text: str) -> bool:
    """Похоже ли это на вопрос, а не на команду."""
    t = (text or "").lower()
    if re.search(r"^\s*(что|кто|где|когда|почему|зачем|как|откуда|сколько)\b", t):
        return True
    return bool(re.search(r"\?\s*$", (text or "").strip()))


# ─── Обращение к Википедии ────────────────────────────────────

@dataclass
class Hit:
    """Одна найденная статья."""
    title: str
    snippet: str
    url: str
    lang: str
    score: float = 0.0

    def plain(self) -> str:
        """Выжимка без html-разметки и ссылок «[1]»."""
        text = re.sub(r"<[^>]+>", "", self.snippet)
        text = re.sub(r"\[\d+\]", "", text)
        text = (text.replace("&quot;", '"').replace("&amp;", "&")
                    .replace("&lt;", "<").replace("&gt;", ">")
                    .replace("&#039;", "'").replace("&nbsp;", " "))
        return WHITESPACE.sub(" ", text).strip()


def _fetch(url: str, params: dict) -> dict | None:
    """GET с json-ответом. Любая ошибка — None, а не исключение:
    отсутствие интернета не должно ронять разговор."""
    full = f"{url}?{urllib.parse.urlencode(params)}"
    key = (url, full)
    cached = _cache.get(key)
    if cached and time.time() - cached[0] < CACHE_TTL:
        return cached[1]

    try:
        request = urllib.request.Request(full, headers={
            "User-Agent": USER_AGENT,
            "Accept": "application/json",
        })
        with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
            data = json.loads(response.read().decode("utf-8", "replace"))
    except Exception as exc:
        log.info("Википедия недоступна (%s): %s", lang_of(url), exc)
        return None

    _cache[key] = (time.time(), data)
    return data


def lang_of(url: str) -> str:
    match = re.search(r"//(\w+)\.wikipedia", url)
    return match.group(1) if match else "?"


def search(query: str, lang: str = "ru", limit: int = 3) -> list[Hit]:
    """Полнотекстовый поиск по Википедии.

    Именно list=search, а не opensearch: он понимает обычный
    вопрос на русском и находит статью, тогда как opensearch
    требует почти точного заголовка.
    """
    data = _fetch(API.format(lang=lang), {
        "action": "query", "list": "search", "srsearch": query,
        "srlimit": limit, "srprop": "snippet", "format": "json",
        "utf8": 1,
    })
    if not data:
        return []

    found = []
    for index, item in enumerate(data.get("query", {}).get("search", [])):
        title = item.get("title", "")
        if not title:
            continue
        found.append(Hit(
            title=title,
            snippet=item.get("snippet", ""),
            url=f"https://{lang}.wikipedia.org/wiki/"
                + urllib.parse.quote(title.replace(" ", "_")),
            lang=lang,
            # Первый результат самый релевантный — метка гаснет
            # вниз, чтобы первый точно считался лучшим.
            score=1.0 - index * 0.25,
        ))
    return found


# Слова, которые показывают, что статья не про то, что спросили.
# В них почти всегда встретилась статья-ловушка: «Запросы «X»
# перенаправляются сюда», списки, годы рождения и т. п.
BAD_SNIPPET = re.compile(
    r"перенаправляются|может означать|значения|дисambig|наambiguation|"
    r"список\s|may\s+refer|disambiguation|родившиеся|умершие|"
    r"см\.\s|см\s+также|различных\s+значен|фильм\s+\d{4}", re.I)


def relevance(hit: Hit, query: str) -> float:
    """Насколько найденное отвечает на вопрос."""
    if not hit.title or not hit.snippet:
        return 0.0
    score = hit.score
    if BAD_SNIPPET.search(hit.snippet):
        score -= 0.7
    # Чем короче выжимка, тем ближе она к началу статьи, тем
    # вероятнее это прямое определение.
    length = len(hit.snippet)
    if length < 400:
        score += 0.15
    # Слова вопроса не должны оставаться в ответе
    if query.lower() in hit.title.lower():
        score += 0.2
    return score


# ─── Ответ ────────────────────────────────────────────────────

@dataclass
class Answer:
    """Готовый ответ Норы."""
    text: str                      # что сказать пользователю
    found: bool = False
    source: str = ""               # название источника
    url: str = ""                  # ссылка
    alternatives: list[Hit] = field(default_factory=list)


def answer(question: str) -> Answer:
    """Ищет ответ на произвольный вопрос.

    Порядок источников: русская Википедия → английская. Если оба
    молчат, честно говорим об этом и даём ссылку на поиск.
    """
    query = clean_question(question)
    if not query:
        return Answer(
            "Уточните вопрос — я не поняла, что искать.\n"
            "Например: «что такое фотосинтез» или «кто такие римляне».")

    best: Hit | None = None
    best_score = 0.35           # ниже — считаем, что не нашли
    others: list[Hit] = []

    for lang in ("ru", "en"):
        for hit in search(query, lang=lang, limit=3):
            score = relevance(hit, query)
            if score > best_score:
                best, best_score = hit, score
            elif score > 0.2:
                others.append(hit)
        if best:
            break              # русская Википедия ответила — довольно

    if best:
        body = best.plain()
        if len(body) > 420:
            body = body[:420].rstrip() + "…"
        # Ссылку на статью в ответ не вставляем: пользователь просил
        # не показывать, откуда взята информация. Поля source и url
        # в Answer остаются — их можно использовать программно.
        lines = [f"{best.title}:", body]
        if others:
            extra = ", ".join(h.title for h in others[:2])
            lines.append(f"Ещё по теме: {extra}")
        return Answer("\n".join(lines), found=True,
                      source=f"Википедия ({best.lang})", url=best.url,
                      alternatives=others[:3])

    # Название источника и ссылку на поисковик тоже убираем —
    # по той же причине. Ответ остаётся полезным: подсказываем,
    # что делать, вместо того чтобы уводить куда-то.
    return Answer(
        "Не нашла точного ответа. Попробуй переформулировать "
        "вопрос или спросить проще — например: «кто такие римляне».",
        found=False)


def looks_like_fact(question: str) -> bool:
    """Похож ли вопрос на запрос факта (а не на разговор)."""
    return looks_like_question(question) or bool(clean_question(question))


if __name__ == "__main__":
    import sys

    logging.basicConfig(level=logging.INFO, format="%(message)s")
    questions = sys.argv[1:] or [
        "что такое фотосинтез",
        "кто такие римляне",
        "столица Австралии",
        "как работает двигатель внутреннего сгорания",
        "сколько стоит биткоин сегодня",
    ]
    for q in questions:
        print("═" * 60)
        print("Вопрос:", q)
        print("  ищу:", clean_question(q))
        result = answer(q)
        print("  " + result.text.replace("\n", "\n  "))
        print(f"  → {'найдено' if result.found else 'не найдено'}")
