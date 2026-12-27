"""Тесты Brain — памяти фактов и обучения."""


def test_remember_and_recall(brain):
    brain.remember("имя", "Алекс")
    assert brain.recall("имя") == "Алекс"


def test_recall_missing_returns_none(brain):
    assert brain.recall("нет такого") is None


def test_forget(brain):
    brain.remember("город", "Москва")
    brain.forget("город")
    assert brain.recall("город") is None


def test_search_facts(brain):
    brain.remember("любимый цвет", "синий")
    brain.remember("город", "Москва")
    found = brain.search_facts("люб")
    assert ("любимый цвет", "синий") in found


def test_max_items_eviction(tmp_path):
    from core.nora_brain import Brain
    b = Brain(brain_file=str(tmp_path / "b.json"), max_items=3)
    for i in range(5):
        b.remember(f"факт_{i}", i)
    assert len(b.get_all_facts()) <= 3


def test_learn_name_from_conversation(brain):
    brain.learn_from_conversation("меня зовут Алекс", "Приятно познакомиться")
    assert brain.recall("name") == "Алекс"


def test_learn_age_from_conversation(brain):
    brain.learn_from_conversation("мне 30 лет", "Понял")
    assert brain.recall("age") == 30


def test_persistence(tmp_path):
    from core.nora_brain import Brain
    path = str(tmp_path / "b.json")
    b1 = Brain(brain_file=path)
    b1.remember("ключ", "значение")
    b2 = Brain(brain_file=path)
    assert b2.recall("ключ") == "значение"


def test_context_for_prompt(brain):
    brain.remember("имя", "Алекс")
    prompt = brain.context_for_prompt()
    assert "Алекс" in prompt


def test_context_for_prompt_empty(brain):
    assert brain.context_for_prompt() == ""


def test_corrupted_file_does_not_crash(tmp_path):
    from core.nora_brain import Brain
    path = tmp_path / "bad.json"
    path.write_text("{не json!!!")
    b = Brain(brain_file=str(path))
    assert b.facts == {}
