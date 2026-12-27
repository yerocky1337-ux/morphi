"""Тесты Executor — маршрутизация команд и fallback."""


def test_skill_execution_joke(executor):
    result = executor.execute({"intent": "joke", "confidence": 0.9})
    assert isinstance(result, str) and len(result) > 5


def test_low_confidence_goes_to_llm_fallback(executor):
    """Низкая уверенность → LLM → оффлайн-fallback (мысль/факт, не пусто)."""
    result = executor.execute({"intent": "joke", "confidence": 0.1})
    assert isinstance(result, str) and len(result) > 5


def test_conversation_fallback_offline(executor):
    """Ollama недоступен в тестах — должен быть оффлайн-fallback."""
    result = executor.execute({"intent": "conversation", "confidence": 0.0},
                              user_text="привет")
    assert isinstance(result, str) and len(result) > 3


def test_conversation_greeting(executor):
    result = executor.execute({"intent": "conversation", "confidence": 0.0},
                              user_text="привет, как дела")
    assert isinstance(result, str) and len(result) > 3


def test_reminder_via_executor(executor, reminders):
    result = executor.execute({"intent": "conversation", "confidence": 0.0},
                              user_text="напомни через 30 минут проверить почту",
                              reminders=reminders)
    assert "напоминание" in result.lower() or "напомню" in result.lower()
    assert len(reminders.list_active()) == 1


def test_reminder_empty_text(executor, reminders):
    result = executor.execute({"intent": "conversation", "confidence": 0.0},
                              user_text="напомни",
                              reminders=reminders)
    assert "что напомнить" in result.lower()


def test_skill_error_handled(executor, monkeypatch):
    """Ошибка внутри навыка не должна ронять executor."""
    from core import nora_skills
    def broken(**kw):
        raise RuntimeError("бум")
    monkeypatch.setitem(nora_skills.SKILL_REGISTRY, "self_test", broken)
    result = executor.execute({"intent": "self_test", "confidence": 0.9})
    assert "ошибка" in result.lower()


def test_brain_learns_from_skill(executor, brain):
    before = len(brain.short_term)
    executor.execute({"intent": "joke", "confidence": 0.9},
                     user_text="расскажи шутку")
    assert len(brain.short_term) >= before + 1
