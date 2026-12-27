"""Тесты системы напоминаний."""

from datetime import datetime, timedelta


def test_add_relative(reminders):
    r = reminders.add("Проверить почту", delay_minutes=30)
    assert r.active
    assert not r.due()  # ещё не время
    assert len(reminders.list_active()) == 1


def test_due_after_time(reminders):
    r = reminders.add("Через минуту", delay_minutes=1)
    r.remind_at = datetime.now() - timedelta(minutes=1)  # имитируем прошествие времени
    due = reminders.check()
    assert r in due


def test_room_filter(reminders):
    r = reminders.add("Спальня", delay_minutes=0, room="спальня")
    r.remind_at = datetime.now() - timedelta(minutes=1)
    # Мы не в спальне — не сработает
    assert reminders.check(current_room="кухня") == []
    # Мы в спальне — сработает
    assert r in reminders.check(current_room="спальня")


def test_daily_repeat(reminders):
    r = reminders.add("Витамины", repeat="daily",
                      remind_at=datetime.now() - timedelta(minutes=1))
    first = reminders.check()
    assert r in first
    # После срабатывания следующее — через день
    assert r.remind_at > datetime.now()


def test_cancel(reminders):
    r = reminders.add("Отмена", delay_minutes=5)
    assert reminders.cancel(r.id)
    assert r not in reminders.list_active()
    assert not reminders.cancel("несуществующий-id")


def test_format_reminder(reminders):
    r = reminders.add("Позвонить маме", delay_minutes=10)
    msg = reminders.format_reminder(r)
    assert "Позвонить маме" in msg


def test_add_from_nlu_minutes(reminders):
    r = reminders.add_from_nlu("напомни через 30 минут позвонить маме")
    assert r is not None
    assert "маме" in r.text or "позвонить" in r.text
    # 30 минут от сейчас
    delta = r.remind_at - datetime.now()
    assert 25 < delta.total_seconds() / 60 <= 31


def test_add_from_nlu_hours(reminders):
    r = reminders.add_from_nlu("напомни через 2 часа выключить духовку")
    delta = r.remind_at - datetime.now()
    assert 100 < delta.total_seconds() / 60 <= 126  # ~2 часа


def test_add_from_nlu_daily(reminders):
    r = reminders.add_from_nlu("напоминай каждый день в 8 вечера принимать витамины")
    assert r is not None
    assert r.repeat == "daily"


def test_persistence(tmp_path):
    from tasks.nora_reminders import ReminderSystem
    path = str(tmp_path / "rem.json")
    rs1 = ReminderSystem(path)
    rs1.add("Персистентное", delay_minutes=10)
    rs2 = ReminderSystem(path)
    assert len(rs2.list_active()) == 1
    assert rs2.list_active()[0].text == "Персистентное"


def test_to_from_dict_roundtrip(reminders):
    r = reminders.add("Раундтрип", delay_minutes=15)
    data = r.to_dict()
    from tasks.nora_reminders import Reminder
    r2 = Reminder.from_dict(data)
    assert r2.text == r.text
    assert r2.id == r.id
    assert r2.remind_at == r.remind_at
