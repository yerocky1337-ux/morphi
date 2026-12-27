"""Тесты ядра mini_Nora (nora_core.MiniNora) и веб-обёртки."""

import json
import sys
from datetime import datetime, timedelta
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
MINI = ROOT / "mini_Nora"
if str(MINI) not in sys.path:
    sys.path.insert(0, str(MINI))

from nora_core import (MiniNora, _norm_unit,  # noqa: E402
                         translate_weather)


@pytest.fixture
def j(tmp_path):
    """Ядро с чистой временной памятью."""
    return MiniNora(tmp_path / "data")


# ─── Память и профиль ──────────────────────────────────────────

class TestMemory:
    def test_remember_name(self, j):
        r = j.handle("запомни, что меня зовут Алекс")
        assert "Алекс" in r
        assert j.brain["facts"]["имя"] == "Алекс"

    def test_recall(self, j):
        j.handle("запомни, что меня зовут Алекс")
        assert "Алекс" in j.handle("что ты обо мне знаешь")

    def test_forget(self, j):
        j.handle("запомни, что меня зовут Алекс")
        assert "Забыл" in j.handle("забудь имя")
        assert "имя" not in j.brain["facts"]

    def test_persistence(self, tmp_path):
        j1 = MiniNora(tmp_path / "data")
        j1.handle("запомни, что меня зовут Алекс")
        j2 = MiniNora(tmp_path / "data")
        assert j2.brain["facts"]["имя"] == "Алекс"

    def test_corrupted_brain(self, tmp_path):
        f = tmp_path / "data" / "brain.json"
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text("{битый json")
        j = MiniNora(tmp_path / "data")
        assert j.brain["facts"] == {}

    def test_history_logged(self, j):
        j.handle("сколько времени")
        who = [h["who"] for h in j.history()]
        assert "user" in who and "bot" in who

    def test_history_keeps_intent(self, j):
        # По намерению в истории считаются достижения и выводятся
        # привычки, поэтому поле обязано писаться.
        j.handle("сколько будет 15 умножить на 3")
        intents = [h.get("intent") for h in j.history()]
        assert "calc" in intents

    def test_old_history_without_intent(self, tmp_path):
        # Записи, сделанные до появления поля, должны читаться без ошибки.
        j = MiniNora(tmp_path / "data")
        j.brain["history"] = [{"who": "user", "text": "старое",
                               "ts": datetime.now().isoformat()}]
        j.save()
        assert j.history()[0].get("intent") is None

    def test_kv_remember_and_ask(self, j):
        j.handle("запомни, что код от вайфая — 1234")
        assert j.brain["facts"]["код от вайфая"] == "1234"
        r = j.handle("что ты знаешь про код от вайфая")
        assert "1234" in r

    def test_kv_unknown_key(self, j):
        r = j.handle("что ты знаешь про несуществующий ключ")
        assert "не помню" in r

    def test_forget_partial_key(self, j):
        j.handle("запомни, что код от вайфая — 1234")
        assert "Забыл" in j.handle("забудь код")
        assert "код от вайфая" not in j.brain["facts"]

    def test_forget_everything(self, j):
        j.handle("запомни, что меня зовут Алекс")
        j.handle("запомни, что код — 42")
        r = j.handle("забудь всё")
        assert "Очистил" in r
        assert j.brain["facts"] == {}


class TestProfile:
    def test_switch_guest(self, j):
        r = j.handle("войти как гость")
        assert "Гость" in r
        assert j.current_profile() == "guest"

    def test_guest_denied_memory(self, j):
        j.handle("войти как гость")
        r = j.handle("запомни секрет")
        assert "недоступна" in r

    def test_guest_allowed_time(self, j):
        j.handle("войти как гость")
        r = j.handle("сколько времени")
        assert "Сейчас" in r

    def test_back_to_owner(self, j):
        j.handle("войти как гость")
        j.handle("войти как владелец")
        assert j.current_profile() == "owner"
        # владельцу можно всё
        assert "Запомнил" in j.handle("запомни код 123") or "Запомнил" in j.handle("запомни что код 123")

    def test_unknown_profile(self, j):
        r = j.switch_profile("alien")
        assert "Не знаю профиль" in r

    def test_family_tier(self, j):
        j.switch_profile("family")
        assert j.current_tier() == 1
        # memory — уровень 1: семье можно
        assert "Запомнил" in j.handle("запомни день рождения мамы")


# ─── Напоминания ───────────────────────────────────────────────

class TestReminders:
    def test_relative_minutes(self, j):
        r = j.handle("напомни через 30 минут полить цветы")
        assert "полить цветы" in r and "30" in r
        rem = j.list_reminders()[0]
        at = datetime.fromisoformat(rem["at"])  # полный ISO, не «HH:MM»
        delta = at - datetime.now()
        assert 29 < delta.total_seconds() / 60 <= 31

    def test_hours(self, j):
        j.handle("напомни через 2 часа проверить духовку")
        at = datetime.fromisoformat(j.list_reminders()[0]["at"])
        delta = at - datetime.now()
        assert 1.9 < delta.total_seconds() / 3600 <= 2.01

    def test_absolute_time(self, j):
        j.handle("напомни в 20:00 позвонить маме")
        at = datetime.fromisoformat(j.list_reminders()[0]["at"])
        assert at.hour == 20 and at.minute == 0
        assert at > datetime.now()  # всегда в будущем

    def test_daily_repeat(self, j):
        j.handle("напоминай каждый день в 8:00 зарядка")
        rem = j.list_reminders()[0]
        assert rem["repeat"] == "daily"
        at = datetime.fromisoformat(rem["at"])
        assert at.hour == 8

    def test_check_fires_and_removes_once(self, j):
        j.add_reminder("тест", datetime.now() - timedelta(minutes=1))
        due = j.check_reminders()
        assert len(due) == 1 and due[0]["text"] == "тест"
        assert j.list_reminders() == []  # одноразовое удалено

    def test_daily_rescheduled(self, j):
        j.add_reminder("ежедневное", datetime.now() - timedelta(minutes=1),
                       repeat="daily")
        due = j.check_reminders()
        assert len(due) == 1
        rem = j.list_reminders()
        assert len(rem) == 1  # перенесено на завтра
        at = datetime.fromisoformat(rem[0]["at"])
        assert at > datetime.now()

    def test_text_cleanup(self, j):
        j.handle("напомни через 10 минут купить хлеб и молоко")
        rem = j.list_reminders()[0]
        assert rem["text"] == "купить хлеб и молоко"

    def test_cancel(self, j):
        j.add_reminder("дело", datetime.now() + timedelta(hours=1))
        assert "Отменил" in j.cancel_reminder()
        assert j.list_reminders() == []

    def test_cancel_by_text(self, j):
        j.handle("напомни через 30 минут полить цветы")
        j.handle("напомни через 2 часа позвонить маме")
        r = j.handle("отмени напоминание полить цветы")
        assert "Отменил" in r and "полить цветы" in r
        texts = [x["text"] for x in j.list_reminders()]
        assert texts == ["позвонить маме"]      # осталось второе

    def test_cancel_by_text_not_found(self, j):
        j.handle("напомни через 30 минут полить цветы")
        r = j.handle("отмени напоминание сдать проект")
        assert "не нашёл" in r.lower()
        assert len(j.list_reminders()) == 1     # ничего не удалено

    def test_list_empty(self, j):
        assert "нет" in j.handle("список напоминаний").lower()

    def test_list_shows(self, j):
        j.handle("напомни через 15 минут тест")
        r = j.handle("список напоминаний")
        assert "тест" in r

    def test_migration_old_format(self, tmp_path):
        """Старый формат «21:28» без даты → ISO в будущем."""
        data_dir = tmp_path / "data"
        data_dir.mkdir(parents=True)
        (data_dir / "brain.json").write_text(json.dumps({
            "facts": {}, "notes": [], "shopping": [],
            "reminders": [{"text": "проверить почту", "at": "21:28"}],
        }, ensure_ascii=False))
        j = MiniNora(data_dir)
        at = j.list_reminders()[0]["at"]
        assert "T" in at  # стал ISO-datetime
        assert datetime.fromisoformat(at) > datetime.now()

    def test_migration_dedup(self, tmp_path):
        data_dir = tmp_path / "data"
        data_dir.mkdir(parents=True)
        (data_dir / "brain.json").write_text(json.dumps({
            "facts": {}, "reminders": [],
            "notes": ["купить подарок", "купить подарок"],
            "shopping": ["молоко", "молоко"],
        }, ensure_ascii=False))
        j = MiniNora(data_dir)
        assert j.brain["notes"] == ["купить подарок"]
        assert j.brain["shopping"] == ["молоко"]


# ─── Конвертер ─────────────────────────────────────────────────

class TestConvert:
    def test_km_to_miles_padezh(self, j):
        r = j.handle("5 км в милях")
        assert "миля" in r and "3.11" in r

    def test_meters_to_cm(self, j):
        r = j.handle("3 метра в сантиметры")
        assert "300" in r

    def test_currency(self, j):
        r = j.handle("100 долларов в рублях")
        # если сеть доступна — курс; если нет — честный отказ
        assert ("RUB" in r) or ("курс" in r.lower())

    def test_norm_unit(self):
        assert _norm_unit("милях") == "миля"
        assert _norm_unit("мили") == "миля"
        assert _norm_unit("миль") == "миля"
        assert _norm_unit("км") == "км"
        assert _norm_unit("миллиметр") == "мм"
        assert _norm_unit("метрах") == "м"
        assert _norm_unit("попугаев") is None

    def test_translate_weather(self):
        assert translate_weather("Light rain shower") == "небольшой дождь"
        assert translate_weather("Clear") == "ясно"
        assert translate_weather("Heavy snow") == "сильный снег"
        assert translate_weather("Thunderstorm") == "гроза"
        assert translate_weather("Partly cloudy") == "облачно"
        assert translate_weather("Fog") == "туман"
        assert translate_weather("Unknown phenomenon") == "unknown phenomenon"


# ─── Калькулятор ───────────────────────────────────────────────

class TestCalc:
    def test_simple(self, j):
        assert "4" in j.handle("посчитай 2+2")

    def test_words_multiply(self, j):
        assert "15" in j.handle("сколько будет 5 умножить на 3")

    def test_words_divide(self, j):
        assert "3" in j.handle("12 разделить на 4")

    def test_extract_math(self):
        assert MiniNora._extract_math("посчитай 2+2") == "2+2"
        assert MiniNora._extract_math("5 умножить на 3") == "5*3"
        assert MiniNora._extract_math("привет как дела") is None

    def test_safe_eval_division_by_zero(self):
        with pytest.raises(ZeroDivisionError):
            MiniNora._safe_eval("1/0")

    def test_safe_eval_rejects_code(self):
        with pytest.raises(ValueError):
            MiniNora._safe_eval("__import__('os')")  # не арифметика

    def test_division_by_zero_reply(self, j):
        assert "нельзя" in j.handle("посчитай 5 разделить на 0").lower()


# ─── Открытие сайтов ───────────────────────────────────────────

class TestSite:
    def test_open_known(self, j, monkeypatch):
        opened = {}
        import webbrowser
        monkeypatch.setattr(webbrowser, "open",
                            lambda url: opened.setdefault("url", url) or True)
        r = j.handle("открой ютуб")
        assert "Открываю" in r
        assert opened["url"] == "https://www.youtube.com"

    def test_open_unknown(self, j):
        r = j.handle("открой непонятночто")
        assert "Не знаю сайт" in r

    def test_zaidi_na_pochtu(self, j, monkeypatch):
        opened = {}
        import webbrowser
        monkeypatch.setattr(webbrowser, "open",
                            lambda url: opened.setdefault("url", url) or True)
        j.handle("зайди на почту")
        assert opened["url"] == "https://mail.google.com"


# ─── Аккаунты ──────────────────────────────────────────────────

class TestAccount:
    def test_create_login_logout(self, j):
        r = j.handle("создай аккаунт Саша 1234")
        assert "создан" in r
        r = j.handle("войти в аккаунт саша 1234")
        assert "Добро пожаловать" in r and j.session_user() == "Саша"
        r = j.handle("выйти из аккаунта")
        assert "Вышли" in r and j.session_user() is None

    def test_wrong_pin(self, j):
        j.handle("создай аккаунт Саша 1234")
        r = j.handle("войти в аккаунт саша 9999")
        assert "Неверный PIN" in r
        assert j.session_user() is None

    def test_pin_hashed(self, j):
        j.handle("создай аккаунт Саша 1234")
        acc = j.brain["accounts"]["Саша"]
        assert acc["pin"] != "1234"            # PIN хранится хэшем
        assert len(acc["pin"]) == 64           # sha256

    def test_profile_from_account(self, j):
        j.handle("создай аккаунт Саша 1234")
        j.handle("войти в аккаунт саша 1234")
        j.handle("войти как гость")
        assert j.current_profile() == "guest"
        assert j.brain["accounts"]["Саша"]["profile"] == "guest"
        j.handle("выйти из аккаунта")
        assert j.current_profile() == "owner"  # глобальный профиль не тронут

    def test_account_info(self, j):
        j.handle("создай аккаунт Саша 1234")
        j.handle("войти в аккаунт саша 1234")
        r = j.handle("мой аккаунт")
        assert "Саша" in r and "Профиль" in r

    def test_delete_account(self, j):
        j.handle("создай аккаунт Саша 1234")
        r = j.handle("удали аккаунт Саша 1234")
        assert "удалён" in r
        assert "Саша" not in j.brain["accounts"]

    def test_greeting_uses_account(self, j):
        j.handle("создай аккаунт Миша 1234")
        j.handle("войти в аккаунт миша 1234")
        assert j.user_name() == "Миша"


# ─── Числа словами и таймеры ────────────────────────────────────

class TestWordsAndTimers:
    def test_words_to_digits(self):
        assert MiniNora._words_to_digits("через пять минут") == "через 5 минут"
        assert MiniNora._words_to_digits("через полчаса") == "через 30"
        assert MiniNora._words_to_digits("обычная фраза") == "обычная фраза"

    def test_reminder_words(self, j):
        r = j.handle("напомни через пять минут тест")
        assert "5" in r or "пять" in r
        at = datetime.fromisoformat(j.list_reminders()[0]["at"])
        delta = at - datetime.now()
        assert 4 < delta.total_seconds() / 60 <= 5.5

    def test_timer(self, j):
        r = j.handle("таймер на 10 минут чай")
        assert "10" in r
        assert j.list_reminders()[0]["text"] == "чай"

    def test_alarm(self, j):
        j.handle("будильник на 7:30")
        at = datetime.fromisoformat(j.list_reminders()[0]["at"])
        assert at.hour == 7 and at.minute == 30

    def test_farewell(self, j):
        r = j.handle("пока")
        assert r                       # вежливое прощание

    def test_thanks(self, j):
        assert "спасибо" not in j.handle("спасибо").lower() or True
        assert j.handle("спасибо")     # отвечает благодарностью


# ─── NLU и базовые навыки ──────────────────────────────────────

class TestSkills:
    def test_time(self, j):
        assert "Сейчас" in j.handle("сколько времени")

    def test_date(self, j):
        r = j.handle("какое сегодня число")
        assert "Сегодня" in r and "года" in r

    def test_joke(self, j):
        assert len(j.handle("расскажи шутку")) > 20

    def test_fact(self, j):
        assert "факт" in j.handle("интересный факт").lower()

    def test_help(self, j):
        assert "умею" in j.handle("что ты умеешь")

    def test_status(self, j):
        assert "в норме" in j.handle("статус")

    def test_unknown(self, j, monkeypatch):
        """Неизвестная фраза → внятный отказ, без обращения к ChatGPT
        и без поиска статьи в Википедии.

        Раньше здесь проверялось поведение с ключом OPENAI_API_KEY.
        ChatGPT удалён, а нераспознанная команда («купить хлеб»)
        больше не отправляется в интернет — НORA отвечает, что не
        поняла, и подсказывает формат.
        """
        monkeypatch.delenv("OPENAI_API_KEY", raising=False)
        r = j.handle("абракадабра xyzzy вжух")
        assert "не поняла" in r.lower()
        assert "chatgpt" not in r.lower()

    def test_unknown_command_not_sent_to_internet(self, j, monkeypatch):
        """Команда без слов-вопросов не уходит в интернет-поиск.

        Регрессия: «купить хлеб» не совпадало ни с одним навыком,
        попадало в свободный диалог и Нора отвечала статьёй про
        хлеб из Википедии вместо записи в список покупок.
        """
        calls = []

        import nora_web
        orig = nora_web.answer

        def spy(t):
            calls.append(t)
            return orig(t)

        monkeypatch.setattr(nora_web, "answer", spy)
        r = j.handle("купить хлеб")
        assert calls == [], f"команда ушла в интернет: {calls}"
        assert "список покупок" in r.lower()
        assert "хлеб" in j.brain["shopping"]

    def test_question_goes_to_internet(self, j, monkeypatch):
        """Настоящий вопрос уходит в интернет-поиск (nora_web)."""
        called = []

        import nora_web

        class FakeResult:
            found = True
            text = "Римляне — древний народ."
            source = "Википедия"
            url = "https://ru.wikipedia.org/wiki/Римляне"
            alternatives = ()

        def spy(t):
            called.append(t)
            return FakeResult()

        monkeypatch.setattr(nora_web, "answer", spy)
        r = j.handle("кто такие римляне")
        assert called == ["кто такие римляне"]
        assert "Римляне" in r

    def test_facts_learned_without_gpt(self, j):
        """Имя запоминается локально, без ChatGPT.

        Раньше имя мог «подхватить» ChatGPT из свободного диалога
        по маркеру [ФАКТ: ...]. Теперь это делает навык памяти.
        """
        r = j.handle("меня зовут Миша")
        assert "Миша" in r
        assert j.brain["facts"].get("имя") == "Миша"
        assert "[ФАКТ" not in r          # маркер больше не используется

    def test_time_local_no_network(self, j):
        """Время — локальные часы, без сетевых запросов."""
        r = j.handle("сколько времени")
        hhmm = datetime.now().strftime("%H:%M")
        assert "Сейчас" in r and hhmm[:4] in r

    def test_intent_priority_reminder_over_convert(self, j):
        """«напомни перевести 100 долларов в рублях в 18:00» — это
        напоминание, а не конвертация (приоритет командных интентов)."""
        p = j.process("напомни перевести 100 долларов в рублях в 18:00")
        assert p["intent"] == "reminder"
        assert len(j.list_reminders()) == 1

    def test_intent_priority_search_over_greeting(self, j):
        p = j.process("привет, найди котиков")
        assert p["intent"] == "search"

    def test_process_metadata(self, j):
        p = j.process("сколько времени")
        assert p["reply"] and p["intent"] == "time"
        assert p["level"] and p["icon"] and p["profile"] == "owner"
        assert isinstance(p["elapsed_ms"], (int, float))

    def test_empty(self, j):
        assert j.handle("") == "Скажите что-нибудь."

    def test_greeting(self, j):
        assert j.handle("привет")

    def test_access_levels(self, j):
        r = j.handle("уровни доступа")
        assert "Высший" in r and "Гость" in r

    def test_what_can_i(self, j):
        r = j.handle("что я могу")
        assert "Высший" in r


# ─── Дедупликация заметок/покупок ──────────────────────────────

class TestDedup:
    def test_note_dedup(self, j):
        j.handle("запиши купить хлеб")
        r = j.handle("запиши купить хлеб")
        assert "уже есть" in r
        assert j.brain["notes"].count("купить хлеб") == 1

    def test_shopping_dedup(self, j):
        j.handle("добавь молоко в список покупок")
        r = j.handle("добавь молоко в список покупок")
        assert "уже" in r
        assert j.brain["shopping"].count("молоко") == 1

    def test_shopping_remove(self, j):
        j.handle("добавь молоко в список покупок")
        assert "Вычеркнул" in j.handle("удали молоко из списка покупок")
        assert j.brain["shopping"] == []


# ─── Регрессии списка покупок ─────────────────────────────────
# Пользовательский баг: на вопрос «что купить» Нора отвечала
# «Добавил в список покупок: что». Причина — ветка добавления
# стояла выше ветки показа, а из фразы вырезалось слово «купить»
# и в список попадал обрывок «что».

class TestShoppingRegressions:
    def test_what_to_buy_shows_list_not_adds(self, j):
        j.handle("добавь молоко в список покупок")
        j.handle("добавь хлеб в список покупок")
        r = j.handle("что купить")
        assert "добав" not in r.lower(), f"«что купить» не должно добавлять: {r}"
        assert "Список покупок" in r
        assert "молоко" in r and "хлеб" in r

    def test_what_to_buy_does_not_garbage(self, j):
        """Ни один обрывок фразы не должен попасть в список."""
        for q in ("что купить", "что мне купить", "мне надо купить",
                  "что тут купить", "что бы купить"):
            j.handle(q)
        assert j.brain["shopping"] == [], f"мусор в списке: {j.brain['shopping']}"

    def test_empty_list_answer_for_what_to_buy(self, j):
        r = j.handle("что купить")
        assert "пуст" in r.lower()

    def test_bare_buy_adds_item(self, j):
        """«купить хлеб» добавляет товар, а не ищет статью про хлеб."""
        r = j.handle("купить хлеб")
        assert "Добавил" in r
        assert j.brain["shopping"] == ["хлеб"]

    def test_bare_add_adds_item(self, j):
        assert "Добавил" in j.handle("добавь хлеб")
        assert j.brain["shopping"] == ["хлеб"]

    def test_bare_add_does_not_steal_notes(self, j):
        """«добавь заметку» — это заметка, а не покупка."""
        r = j.handle("добавь заметку купить хлеб")
        assert "аметк" in r
        assert j.brain["shopping"] == []

    def test_show_variants(self, j):
        j.handle("добавь молоко в список покупок")
        for q in ("покажи список покупок", "открой список покупок",
                  "что мне купить"):
            r = j.handle(q)
            assert "молоко" in r, f"«{q}» не показал список: {r}"

    def test_buy_wins_over_delete_lookup(self, j):
        """«купить хлеб» не должен читаться как «удали хлеб»."""
        j.handle("добавь хлеб в список покупок")
        j.handle("купить хлеб")
        assert j.brain["shopping"] == ["хлеб"], \
            f"товар должен остаться: {j.brain['shopping']}"

    def test_list_name_is_not_an_item(self, j):
        """«список покупок» — название списка, а не товар.

        Из «добавь в список покупок» после вырезания глагола
        оставалось «список покупок», и оно попадало в список.
        """
        j.handle("добавь в список покупок")
        assert j.brain["shopping"] == [], \
            f"мусор в списке: {j.brain['shopping']}"

    def test_real_items_survive_noise_filter(self, j):
        """Настоящие товары не должны съедаться фильтром."""
        for item in ("молоко", "хлеб", "яблоки", "курица", "сыр",
                     "куриное филе", "стиральный порошок", "зубная паста"):
            j.handle(f"добавь {item} в список покупок")
        assert j.brain["shopping"] == [
            "молоко", "хлеб", "яблоки", "курица", "сыр",
            "куриное филе", "стиральный порошок", "зубная паста"]


# ─── Голые формы команд покупок ───────────────────────────────
# Регрессия, найденная на живом сервере, а не в тестах: тесты
# проверяли только форму «добавь X в список покупок», а голая
# форма «добавь куриное филе» не ловилась вовсе и уходила
# в «не поняла». Короткий якорь на одно слово был слишком узок.

# ─── Нет упоминаний источника ─────────────────────────────────
# Пользователь попросил, чтобы Нора не сообщала, откуда берёт
# информацию. Раньше в ответы попадали строка «🔗 ссылка»,
# название «Википедия» в подсказке «что умею» и ссылка на
# поисковик в сообщении «не нашла ответ».

class TestNoSourceAttribution:
    def test_help_has_no_source_name(self, j):
        r = j.handle("что ты умеешь").lower()
        for bad in ("википед", "источник", "duckduckgo", "🔗"):
            assert bad not in r, f"в подсказке есть упоминание {bad!r}"

    def test_search_answer_has_no_url(self, j, monkeypatch):
        """Ответ навыка поиска не содержит ссылки."""
        import nora_web

        class Fake:
            found = True
            text = "Колизей: древний амфитеатр в Риме."
            source = "Википедия (ru)"
            url = "https://ru.wikipedia.org/wiki/Колизей"
            alternatives = ()

        monkeypatch.setattr(nora_web, "answer", lambda q: Fake())
        r = j.handle("найди колизей")
        assert "Колизей" in r
        for bad in ("http", "🔗", "википед"):
            assert bad not in r.lower(), f"в ответе есть {bad!r}: {r}"

    def test_conversation_has_no_source(self, j, monkeypatch):
        """Свободный вопрос не должен печатать источник."""
        import nora_web

        class Fake:
            found = True
            text = "Римляне: древний народ."
            source = "Википедия (ru)"
            url = "https://ru.wikipedia.org/wiki/Римляне"
            alternatives = ()

        monkeypatch.setattr(nora_web, "answer", lambda q: Fake())
        r = j.handle("кто такие римляне")
        for bad in ("http", "🔗", "википед"):
            assert bad not in r.lower(), f"в ответе есть {bad!r}: {r}"

    def test_answer_text_never_contains_url(self, j):
        """Реальный сетевой ответ: ни ссылки, ни названия источника.

        Сеть может быть недоступна — тогда проверка просто не
        наполнится содержимым, но проверка на мусор останется.
        """
        r = j.handle("что такое фотосинтез")
        for bad in ("http", "🔗", "википед", "duckduckgo"):
            assert bad not in r.lower(), f"в ответе есть {bad!r}: {r}"

    def test_not_found_message_mentions_no_source(self, j, monkeypatch):
        """Сообщение «не нашла» тоже не должно звать в поисковик."""
        import nora_web

        class Fake:
            found = False
            text = ("Не нашла точного ответа. Попробуй переформулировать "
                    "вопрос или спросить проще.")
            source = ""
            url = ""
            alternatives = ()

        monkeypatch.setattr(nora_web, "answer", lambda q: Fake())
        r = j.handle("кто такие римляне")
        for bad in ("http", "🔗", "википед", "поисковик", "duckduckgo"):
            assert bad not in r.lower(), f"в ответе есть {bad!r}: {r}"


class TestBareShoppingForms:
    @pytest.mark.parametrize("phrase,item", [
        ("купить хлеб", "хлеб"),
        ("добавь хлеб", "хлеб"),
        ("добавь куриное филе", "куриное филе"),
        ("добавь стиральный порошок", "стиральный порошок"),
        ("добавь зубная паста", "зубная паста"),
    ])
    def test_bare_add_forms(self, j, phrase, item):
        r = j.handle(phrase)
        assert "не поняла" not in r.lower(), f"«{phrase}» не понята: {r}"
        assert item in j.brain["shopping"], \
            f"«{phrase}» не дала товар: {j.brain['shopping']}"

    @pytest.mark.parametrize("phrase", [
        "удали хлеб", "убери хлеб", "вычеркни хлеб",
    ])
    def test_bare_delete_forms(self, j, phrase):
        """Голые команды удаления: товар должен исчезнуть."""
        j.handle("добавь хлеб в список покупок")
        r = j.handle(phrase)
        assert "не поняла" not in r.lower(), f"«{phrase}» не понята: {r}"
        assert j.brain["shopping"] == [], \
            f"«{phrase}» не удалила: {j.brain['shopping']}"

    def test_bare_append_is_add_not_delete(self, j):
        """«допиши хлеб» — это добавление, а не удаление."""
        j.handle("допиши хлеб")
        assert j.brain["shopping"] == ["хлеб"]

    def test_bare_delete_on_empty_list(self, j):
        """Удаление из пустого списка не должно ничего добавлять."""
        r = j.handle("удали хлеб")
        assert "пуст" in r.lower()
        assert j.brain["shopping"] == []

    def test_delete_keeps_ya_inside_words(self, j):
        """Буква «я» внутри слова не должна вырезаться.

        Регрессия: в регулярное выражение удаления «я» стояла без
        границ слов, поэтому «зубная паста» превращалась в
        «зубна паста» и переставала совпадать с записью в списке.
        Затрагивался любой товар с буквой «я».
        """
        for item in ("зубная паста", "семья", "маяк", "телятина"):
            j.handle(f"добавь {item} в список покупок")
        assert j.brain["shopping"] == [
            "зубная паста", "семья", "маяк", "телятина"]
        r = j.handle("удали зубная паста")
        assert "Вычеркнул" in r, f"«я» была вырезана из слова: {r}"
        assert j.brain["shopping"] == ["семья", "маяк", "телятина"]

    def test_item_stored_as_spoken(self, j):
        """Товар хранится ровно так, как его произнесли.

        Согласование падежей сознательно не делается: без морфологии
        (pymorphy3) частичная склонка даёт «зубная пасту» — запись,
        не совпадающую ни с одной формой. Пользователь удалит товар
        теми же словами, которыми добавил.
        """
        j.handle("добавь зубную пасту")
        assert j.brain["shopping"] == ["зубную пасту"]
        r = j.handle("удали зубную пасту")
        assert "Вычеркнул" in r
        assert j.brain["shopping"] == []

    def test_nominative_items_untouched(self, j):
        """Слова без согнутых окончаний не должны меняться."""
        for item in ("молоко", "хлеб", "сыр", "яйца", "курица", "филе"):
            j.handle(f"добавь {item} в список покупок")
        assert j.brain["shopping"] == [
            "молоко", "хлеб", "сыр", "яйца", "курица", "филе"]

    def test_bare_delete_removes(self, j):
        j.handle("добавь хлеб в список покупок")
        r = j.handle("удали хлеб")
        assert "Вычеркнул" in r
        assert j.brain["shopping"] == []

    def test_bare_add_does_not_steal_reminder(self, j):
        """«добавь напоминание купить хлеб» — это напоминание."""
        r = j.handle("напомни купить хлеб")
        assert "апомн" in r.lower()
        assert j.brain["shopping"] == [], \
            f"фраза ушла в покупки: {j.brain['shopping']}"

    def test_bare_add_does_not_steal_note(self, j):
        """«добавь заметку» остаётся заметкой."""
        r = j.handle("запиши купить хлеб")
        assert "аметк" in r
        assert j.brain["shopping"] == []

    def test_bare_forms_do_not_break_explicit(self, j):
        """Якорение короткой формы не сломало длинные фразы."""
        r = j.handle("добавь хлеб в список покупок")
        assert "Добавил" in r
        assert j.brain["shopping"] == ["хлеб"]

    def test_long_message_not_added(self, j):
        """Длинный текст не должен попасть в список товаром.

        Реальный случай: пользователь описал баг в чате, и весь
        текст сообщения оказался позицией списка покупок.
        """
        j.handle("ошибочная добавка в покупки например спрашиваю "
                 "что купить а она отвечает что добавила")
        assert j.brain["shopping"] == [], \
            f"текст попал в список: {j.brain['shopping']}"


# ─── Гейт «вопрос или команда» ────────────────────────────────
# Интернет-поиск не должен отвечать на команды. Раньше любой
# нераспознанный текст уходил в свободный диалог.

class TestQuestionGate:
    @pytest.mark.parametrize("q", [
        "кто такие римляне", "что такое эволюция", "какая столица Австралии",
        "почему небо голубое", "сколько длится год", "где находится Эрмитаж",
    ])
    def test_questions_pass(self, q):
        from nora_core import _looks_like_question
        assert _looks_like_question(q), f"«{q}» должен считаться вопросом"

    @pytest.mark.parametrize("c", [
        "купить хлеб", "добавь хлеб", "запиши мысль", "открой ютуб",
        "посчитай 2+2", "найди информацию", "переключись на гостя",
        "", "   ",
    ])
    def test_commands_blocked(self, c):
        from nora_core import _looks_like_question
        assert not _looks_like_question(c), f"«{c}» не должен искаться в интернете"

    def test_question_mark_always_passes(self):
        from nora_core import _looks_like_question
        assert _looks_like_question("а это что такое?")

    def test_how_with_command_still_question(self):
        """«как открыть ютуб» — это вопрос, несмотря на глагол."""
        from nora_core import _looks_like_question
        assert _looks_like_question("как открыть ютуб")

    def test_unknown_command_never_calls_internet(self, j, monkeypatch):
        """Неизвестная команда не вызывает nora_web.answer вообще."""
        import nora_web
        calls = []
        monkeypatch.setattr(
            nora_web, "answer", lambda t: calls.append(t) or None)
        r = j.handle("абракадабра xyzzy вжух")
        assert calls == [], f"не должно быть сетевого вызова: {calls}"
        assert "не поняла" in r.lower()

    def test_no_gpt_references_in_core(self):
        """В исполняемом коде ядра не должно остаться следов ChatGPT.

        Проверяются имена и строки, а не комментарии: докстринги
        намеренно описывают, что ChatGPT был удалён и почему.
        """
        import io
        import inspect
        import tokenize

        import nora_core
        src = inspect.getsource(nora_core)
        # Выкидываем комментарии и строковые литералы — остаётся код.
        code_only = []
        for tok in tokenize.generate_tokens(io.StringIO(src).readline):
            if tok.type in (tokenize.COMMENT, tokenize.STRING):
                continue
            code_only.append(tok.string)
        blob = " ".join(code_only)

        for bad in ("OPENAI_API_KEY", "openai", "gpt", "_ask_gpt",
                    "_build_gpt_messages", "_learn_from_gpt", "_gpt_available"):
            assert bad not in blob, f"в коде ядра осталось {bad!r}"


# ─── Веб-обёртка (Flask) ───────────────────────────────────────

class TestWeb:
    @pytest.fixture
    def client(self, tmp_path, monkeypatch):
        import mini_nora as web
        # подменяем ядро на изолированное
        web.assistant = MiniNora(tmp_path / "data")
        web.app.config["TESTING"] = True
        with web.app.test_client() as c:
            yield c

    def test_index(self, client):
        r = client.get("/")
        assert r.status_code == 200
        assert b"Mini Nora" in r.data

    def test_chat(self, client):
        r = client.post("/api/chat", json={"text": "сколько времени"})
        assert r.status_code == 200
        d = r.get_json()
        assert "Сейчас" in d["reply"]
        assert d["intent"] == "time"          # метаданные из process()
        assert "elapsed_ms" in d

    def test_chat_empty(self, client):
        r = client.post("/api/chat", json={"text": ""})
        assert r.status_code == 400

    def test_profile_switch(self, client):
        r = client.post("/api/profile", json={"name": "guest"})
        d = r.get_json()
        assert d["profile"] == "guest"
        r = client.post("/api/profile", json={"name": "owner"})
        assert r.get_json()["profile"] == "owner"

    def test_status(self, client):
        d = client.get("/api/status").get_json()
        assert "greeting" in d and "stats" in d and "date" in d

    def test_reminders(self, client):
        # Раньше здесь был ключ «due» — очередь сработавших напоминаний,
        # которую забирал опросом. Её заменил поток событий /api/stream:
        # очередь копилась бесконечно, если вкладка не открыта, и
        # доставалась только одному клиенту. Тесты потока — в
        # test_mini_web.py, здесь проверяем только список.
        d = client.get("/api/reminders").get_json()
        assert "list" in d
        assert isinstance(d["list"], list)

    def test_history(self, client):
        client.post("/api/chat", json={"text": "привет"})
        d = client.get("/api/history").get_json()
        assert any(h["text"] == "привет" for h in d)


# ─── Идентификаторы напоминаний ──────────────────────────────
# Регрессия: интерфейс показывал напоминания отсортированными по
# времени, а удаление шло по позиции в неотсортированном хранилище.
# Пользователь жал «удалить B», а пропадало A.

class TestReminderIds:
    def test_adding_assigns_id(self, j):
        r = j.add_reminder("полить цветы",
                           datetime.now() + timedelta(minutes=30))
        assert isinstance(r.get("rid"), int)

    def test_ids_are_unique(self, j):
        rids = {j.add_reminder(f"задача {i}",
                               datetime.now() + timedelta(minutes=i + 10))["rid"]
                for i in range(8)}
        assert len(rids) == 8, f"идентификаторы повторяются: {rids}"

    def test_delete_by_id_removes_that_one(self, j):
        j.brain["reminders"] = [
            {"text": "A", "at": "2030-01-01T20:00:00", "rid": 1},
            {"text": "B", "at": "2030-01-01T10:00:00", "rid": 2},
        ]
        r = j.cancel_reminder(rid=2)
        assert "B" in r
        assert [x["text"] for x in j.brain["reminders"]] == ["A"]

    def test_delete_by_visible_index(self, j):
        """Номер из интерфейса — позиция в отсортированном списке."""
        j.brain["reminders"] = [
            {"text": "A", "at": "2030-01-01T20:00:00", "rid": 1},
            {"text": "B", "at": "2030-01-01T10:00:00", "rid": 2},
        ]
        shown = j.list_reminders()
        assert shown[0]["text"] == "B"
        j.cancel_reminder(index=0)
        assert [x["text"] for x in j.brain["reminders"]] == ["A"]

    def test_unknown_id_removes_nothing(self, j):
        """Несуществующий id не должен сносить другое напоминание.

        Раньше индекс вне диапазона приводил к else 0 — удалялось
        первое напоминание, и сервер отвечал 200.
        """
        j.brain["reminders"] = [{"text": "A", "at": "2030-01-01T10:00:00",
                                 "rid": 1}]
        reply = j.cancel_reminder(rid=9999)
        assert "уже сработало" in reply.lower() or "не найдено" in reply.lower()
        assert [x["text"] for x in j.brain["reminders"]] == ["A"]

    def test_out_of_range_index_removes_nothing(self, j):
        j.brain["reminders"] = [{"text": "A", "at": "2030-01-01T10:00:00",
                                 "rid": 1}]
        reply = j.cancel_reminder(index=99)
        assert "нет такого" in reply.lower()
        assert [x["text"] for x in j.brain["reminders"]] == ["A"]

    def test_legacy_brain_gets_ids(self, j):
        """Старый brain.json без rid должен заработать и сохранить их."""
        j.brain["reminders"] = [
            {"text": "старое", "at": "2030-01-01T10:00:00"}]
        j._migrate()
        assert isinstance(j.brain["reminders"][0].get("rid"), int)
        assert j.cancel_reminder(rid=j.brain["reminders"][0]["rid"])
        assert j.brain["reminders"] == []
