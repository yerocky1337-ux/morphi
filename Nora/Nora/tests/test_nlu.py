"""Тесты NLU — распознавание интентов."""

import pytest


CASES = [
    # (текст, ожидаемый интент, допустимые альтернативы | None)
    ("сколько времени", "time", None),
    ("который час", "time", None),
    ("какое сегодня число", "date", None),
    ("расскажи шутку", "joke", None),
    ("рассмеши меня", "joke", None),
    ("анекдот", "joke", None),
    ("какая погода", "weather", None),
    ("запомни, что меня зовут Алекс", "memory_store", None),
    ("что ты обо мне знаешь", "memory_ask", None),
    ("забудь всё", "memory_forget", None),
    ("список напоминаний", "reminder_list", None),
    ("отмени напоминание", "reminder_cancel", None),
    ("где я", "where_am_i", None),
    ("моя локация", "where_am_i", None),
    ("что ты видишь", "look_at_screen", None),
    ("посмотри на экран", "look_at_screen", None),
    ("диагностика", "self_test", None),
    ("доброе утро", "morning_routine", None),
    ("спокойной ночи", "night_mode", None),
    ("я дома", "arrived_home", None),
    ("я ушёл", "left_home", None),
    ("режим фокус", "focus_mode", None),
    ("уберись", "clean_home", None),
    ("календарь", "calendar", None),
    ("включи музыку", "music_play", {"music_play", "media_music"}),
]

@pytest.mark.parametrize("text,intent,alt", CASES)
def test_intent(nlu, text, intent, alt):
    result = nlu.parse(text)
    allowed = {intent} | (alt or set())
    assert result["intent"] in allowed, f"{text!r}: {result['intent']} не из {allowed}"


def test_unknown_falls_to_conversation(nlu):
    result = nlu.parse("бла бла бла абракадабра xyzzy")
    assert result["intent"] == "conversation"


def test_confidence_range(nlu):
    result = nlu.parse("сколько времени")
    assert 0.0 <= result["confidence"] <= 1.0


def test_parse_returns_raw(nlu):
    result = nlu.parse("Сколько Времени")
    assert isinstance(result["raw"], str)


def test_specific_keywords_boost_confidence(nlu):
    plain = nlu.parse("погода")["confidence"]
    specific = nlu.parse("какая погода будет, покажи прогноз погоды")["confidence"]
    assert specific >= plain
