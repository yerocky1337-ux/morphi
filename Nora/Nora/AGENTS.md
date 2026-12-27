# AGENTS.md — Нора

## Где код

Корень проекта: `Chat-5/Nora/Nora/` (путь вложенный, `Nora/Nora` не опечатка).
`Chat-5/Nora/` — снимок рантайм-данных от 29.08.2026 (`brain.json`,
`reminders.json`, `profiles/`), не живой. `Chat-5/skills for claude/` — чужие
скиллы, к проекту не относятся.

**Git-репозитория нет** (ни в `Chat-5/`, ни в `Nora/Nora/`). `git pull`,
`git log`, ветки — не работают. CI в `.github/workflows/ci.yml` есть, но
локально ничего не проверяет. Не ссылайся на историю коммитов и не предлагай
`git bisect`.

## Команды (проверены)

```bash
cd Nora/Nora
.venv/bin/python -m pytest tests/ -q                       # все тесты, проходят
.venv/bin/python -m pytest tests/test_regressions.py -q    # один файл
.venv/bin/python -m pytest tests/test_nlu.py -q -k intent  # один тест
.venv/bin/python -m ruff check core ai tasks home system comm   # ровно как в CI
.venv/bin/python core/nora_main.py --mode cli               # консоль
.venv/bin/python core/nora_main.py --mode server            # MQTT-сервер
```

- Линтер гоняется **только** по шести пакетам: `core ai tasks home system comm`.
  `tests/`, `app/`, `client/`, `agent/` не линтуются. `legacy/` исключён намеренно.
- `.venv` — Python 3.14.5, CI — 3.12, ruff `target-version = py310`. Не используй
  синтаксис выше 3.10 без причины.
- `requirements.txt` — серверный набор, `pyproject.toml [project.optional-dependencies]`
  — источник истины по extras (`test`, `voice`, `mqtt`, `server`, …). Ставить:
  `pip install -e ".[test]"`.

## Layout

Плоские пакеты, без `src/`. Точка входа — `core/nora_main.py` (`nora = core.nora_main:main`),
зависимости передаются одним объектом `core/nora_context_deps.Deps`, а не списком
аргументов (раньше из-за ручной передачи падал `server_mode`).

| Путь | Что |
|---|---|
| `core/` | NLU, executor, skills-реестр, brain (факты), speech, scheduler |
| `ai/` | память, RAG, личность/mood, сны, проактивность |
| `home/` | присутствие, vision, follow-me, климат |
| `tasks/` | напоминания, музыка, календарь, еда |
| `comm/` | MQTT, Telegram, REST-blueprint, контекст диалога |
| `system/` | доступ, плагины, health, бэкапы, обновление, sandbox |
| `mini_Nora/` | отдельное демо (Flask, порт 8100), своя логика и свои тесты |
| `Nora_desktop/`, `Nora_desktop_v2/` | macOS, Swift + AppKit, два поколения, ~87 файлов |
| `Nora_windows/` | Electron + TypeScript, отдельный код, общий только дизайн |
| `web_nora/` | статический сайт с Supabase-логином; **не работает**, проекта Supabase нет |

Три клиента и сервер не имеют общего кода. Правка в `Nora_desktop_v2/` не влияет
на Python-сервер и наоборот.

## Разрыв между брифом и кодом — читать до планирования

Бриф описывает целевую архитектуру. В коде её почти нет. Не считай решения
реализованными и не «находи» их в файлах с похожими именами.

| Бриф | Реальность |
|---|---|
| Chroma, коллекция `memory_{user_id}` + фильтр | `ai/nora_rag.py` — одна коллекция `nora_docs`, только документы, диалоги не индексируются |
| Память: рабочая/эпизодическая/семантическая | `core/nora_brain.py` + `ai/nora_memory.py` на JSON (`brain.json`, `longterm_memory.json`) |
| Роли user/developer/admin, `/chat` и `/dev/chat` | `system/nora_access.py` — числовые уровни 0–4, БД и эндпоинтов нет |
| Manifest ed25519, атомарный swap, rollback | `system/nora_update.py` — `git pull` + `pip install`; в не-git каталоге падает |
| LLM не умеет apply/download | `core/nora_skills.py` регистрирует `update_check` → `SelfUpdate().update()` |
| Профиль `profile_{user_id}.yaml` | `profiles/` + `system/nora_profiles.py`, JSON, без user_id |

Вывод: любая задача про изоляцию пользователей, retrieval по памяти или updater —
это **новая реализация**, а не правка существующей. Скажи это прямо и предложи
план, прежде чем писать код.

## Инварианты, которые нельзя нарушить в новом коде

- Изоляция: коллекция на пользователя **и** фильтр `user_id` в метаданных.
  Оба уровня. `user_id` — неизменяемый UUIDv4.
- Роль — только из БД на сервере. Никогда из текста диалога. Даже admin не
  читает чужую память.
- У LLM нет tool на `download`/`apply`. Только `check` и `status`, read-only.
- `update_fact`, не дублирование факта.
- Граница «дня» — пауза > 2 часов, не полночь.
- Ban — только человеком через `/admin`.

## Гочи

- **Live-состояние пишется в cwd, а `data/` — старый снимок (28.09.2026).**
  `core/config.py` задаёт относительные пути (`BRAIN_FILE = "brain.json"`),
  поэтому при запуске из корня проекта `brain.json`, `reminders.json`, `notes.json`
  и остальное появляются в корне. Единственное исключение —
  `system/custom_actions.py` с жёстко зашитым `data/custom_links.json`.
  Не правь `data/*.json`, считая их живыми, и не «исправляй» путь ради симметрии:
  это сменит место хранения пользовательских данных.
- `ConversationContext.update()` вызывает `save()` и пишет `context.json` в cwd.
  Так же ведут себя `LongTermMemory`, `Cogito`, `DecisionEngine` и навыки
  `memory_search`/`memory_summary`/`goals_list`, когда им не передали объект.
  Любой такой тест обязан начинаться с `monkeypatch.chdir(tmp_path)`, иначе
  прогон засоряет корень проекта. Проверка: после `pytest` в корне не должно
  появляться новых `*.json`.
- CI импортирует **каждый** модуль слоёв. Любой модуль с тяжёлой зависимостью
  должен ловить `ImportError` на уровне модуля и выставлять флаг
  (`_RAG_AVAILABLE`, `_FLASK`). Иначе CI падает на импорте, а не на тесте.
- Опциональные зависимости в CI пропускаются только по именам
  `paho, torch, whisper, sounddevice, telegram`. Новую тяжёлую зависимость
  добавляй в этот список осознанно.
- `app/nora_app.py` намеренно имеет `E402`: сначала `sys.path`/cwd, потом импорты.
  Не «чини» это перестановкой импортов.
- Windows-сборка требует Node 22+ из `~/.local/node`:
  `export PATH=$HOME/.local/node/bin:$PATH`, затем `npm run build` / `npm run dist:win`.
- macOS-обновления подписываются Ed25519, ключ `~/.nora/update_key`,
  публикует `Nora_desktop_v2/publish-update.sh` в iCloud Drive. Приватный ключ
  в репозиторий не попадает. Это отдельный от Python-updater механизм.

## Доки

`README.md` и `docs/ARCHITECTURE.md` сверены с кодом 2026-11-12: битые команды
(`run_dashboard.py`, `run_umbrel.py`, `web/`) убраны. Но дата «обновлено» в
остальных `docs/` не гарантирует актуальность — сверяйся с `pyproject.toml` и
`core/nora_main.py`, а не с прозой.

## Стиль работы

Ты третий разработчик, не Нора. Diff'ы — предложения, в прод не применяешь.
Нет доступа к памяти реальных пользователей: данные, случайно попавшие в
контекст, игнорировать и сообщать команде. Сложное — TL;DR сверху. Большой
объём — сначала план, код после «ок». Не выдумывай API и версии. Риск утечки,
регрессии или потери данных — флаг до кода.

Отклонено, не предлагать заново: fine-tuning per user на старте, «другой промпт»
как защита роли, угрозы бана в промпте, автономная самомодификация (только
`propose_edit` + ручное подтверждение), «Ambrella OS» (для G5 — Adélie /
Debian ppc64 / Void ppc64, только 64-бит).