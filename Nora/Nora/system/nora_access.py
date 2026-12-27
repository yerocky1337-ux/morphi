"""Nora Access — уровни доступа (От высшего к ограниченному).

Каждый пользователь имеет уровень доступа.
Уровень определяет, какие команды/функции доступны.

Высший      (0) — без ограничений, владелец
Доверенный  (1) — взрослые, члены семьи
Стандарт    (2) — домочадцы, друзья
Гость       (3) — временный доступ
Ограниченный (4) — ребёнок

Система проверяется в Executor: если уровень не позволяет — ответ «недоступно».
"""

import json
import logging
from pathlib import Path

log = logging.getLogger(__name__)

ACCESS_FILE = "access_config.json"

# ═══════════════════════════════════════════════════════════════
# Конфигурация по умолчанию
# ═══════════════════════════════════════════════════════════════

LEVEL_NAMES = {
    0: "Высший",
    1: "Доверенный",
    2: "Стандарт",
    3: "Гость",
    4: "Ограниченный",
}

TIERS = {
    0: {
        "name": "Высший",
        "icon": "👑",
        "description": "Максимальный доступ. Управление замками, камерами, настройками, системой.",
        "profiles": ["default"],
        "can": "Всё без ограничений: система, замки, камеры, настройки, платежи, обновления.",
        "cannot": "Нет ограничений.",
    },
    1: {
        "name": "Доверенный",
        "icon": "⭐",
        "description": "Почти всё: дом, музыка, заказы. Кроме системных настроек.",
        "profiles": ["default"],
        "can": "Управление домом, свет, уборка, заказ еды, календарь, таймеры, заметки, shopping.",
        "cannot": "Выключение системы, бэкап, обновление, профили, sandbox, экстренные действия.",
    },
    2: {
        "name": "Стандарт",
        "icon": "👤",
        "description": "Основные команды: время, погода, музыка, свет.",
        "profiles": ["default"],
        "can": "Время, дата, погода, новости, поиск, конвертация, шутки, факты, советы, истории.",
        "cannot": "Управление домом (свет/климат), заказ еды, календарь, заметки, покупки.",
    },
    3: {
        "name": "Гость",
        "icon": "🚪",
        "description": "Минимум: время, шутки, музыка, без истории и камер.",
        "profiles": ["guest"],
        "can": "Время, дата, шутки, погода, конвертация, базовые развлечения.",
        "cannot": "Камеры, история, заметки, покупки, дом, таймеры, будильники, личные данные.",
    },
    4: {
        "name": "Ограниченный",
        "icon": "🧒",
        "description": "Ребёнок: игры, сказки, простые вопросы. Без интернета и дома.",
        "profiles": ["child"],
        "can": "Шутки, время, дата, истории, сказки, факты, звуки, чтение вслух.",
        "cannot": "Интернет/поиск, погода, новости, дом, покупки, заметки, календарь.",
    },
}

# Интенты → минимальный уровень для выполнения.
# Правило: чем меньше число, тем выше уровень доступа.
# 0=Высший, 1=Доверенный, 2=Стандарт, 3=Гость, 4=Ограниченный
INTENT_TIERS = {
    # === 0 — Высший (только владелец) ===
    "system_shutdown": 0,
    "system_sleep": 0,
    "file_disk": 0,
    "backup": 0,
    "update_check": 0,
    "automation_add": 0,
    "automation_remove": 0,
    "profiles": 0,
    "sandbox_list": 0,
    "emergency": 0,
    "calendar_add": 0,
    "circadian": 0,
    "eco_toggle": 0,
    "look_at_screen": 0,   # камеры — только Высший
    "who_is_there": 0,     # камеры — только Высший
    "faces": 0,            # распознавание лиц — только Высший

    # === 1 — Доверенный (члены семьи) ===
    "smart_home_light": 1,
    "smart_home_climate": 1,
    "night_mode": 1,
    "morning_routine": 1,
    "cooking_mode": 1,
    "media_music": 1,
    "music_play": 1,
    "food_order": 1,
    "clean_home": 1,
    "patrol": 1,
    "eco_report": 1,
    # ВНИМАНИЕ: look_at_screen / who_is_there / faces намеренно остаются
    # на уровне 0 (Высший) — см. блок выше. Раньше они были продублированы
    # здесь со значением 1, из-за чего ограничение на камеры молча
    # отменялось: dict оставлял последнее значение.
    "calendar": 1,
    "timer_set": 1,
    "timer_list": 1,
    "timer_remove": 1,
    "read_aloud": 1,
    "atmosphere": 1,
    "reminder_list": 1,
    "reminder_cancel": 1,
    "note_add": 1,
    "note_list": 1,
    "note_search": 1,
    "note_remove": 1,
    "shopping_add": 1,
    "shopping_list": 1,
    "shopping_remove": 1,
    "alarm_set": 1,
    "alarm_list": 1,
    "alarm_remove": 1,

    # === 2 — Стандарт (домочадцы, друзья) ===
    "weather": 2,
    "search_internet": 2,
    "open_link": 2,        # «открой <сервис>» — как поиск, уровень Стандарт
    "news": 2,
    "news_topics": 2,
    "convert": 2,
    "time": 2,
    "date": 2,
    "joke": 2,
    "tell_something": 2,
    "interesting_fact": 2,
    "daily_advice": 2,
    "tell_story": 2,
    "dream": 2,
    "dream_list": 2,
    "motivation": 2,
    "good_job": 2,
    "where_am_i": 2,
    "self_test": 2,
    "memory_store": 2,
    "memory_ask": 2,
    "memory_forget": 2,
    "system_status": 2,
    "focus_mode": 2,
    "relax_mode": 2,
    "sound_play": 2,
    "sound_list": 2,
    "sound_stop": 2,
    "thanks_reply": 2,
    "skills": 2,
    "lang_status": 2,
    "rooms_status": 2,
    "trends": 2,
    "predict": 2,

    # === 3 — Гость ===
    # (наследует всё из уровня 2, т.к. проверка "tier <= required" —
    #  гость (3) проходит только те, где required >= 3, поэтому здесь
    #  перечисляем только то, что доступно гостью, а запреты ниже)
    # Базовые развлечения и информация
    "access_my": 3,
    "access_list": 3,

    # === 4 — Ограниченный (ребёнок) ===
    # Дополнительно к базовым. Читает вслух, звуки, развлечения.
    "read_aloud_child": 4,
}

# Команды, запрещённые для гостей Tier 3+
GUEST_FORBIDDEN = [
    "smart_home_light", "smart_home_climate", "night_mode",
    "morning_routine", "cooking_mode", "music_play", "media_music",
    "food_order", "clean_home", "patrol", "look_at_screen",
    "who_is_there", "faces", "shopping_add", "shopping_list",
    "note_list", "note_search", "reminder_list",
    "timer_set", "alarm_set", "eco_toggle", "eco_report",
    "atmosphere", "calendar", "backup", "update_check",
    "automation_add", "profiles", "emergency",
]

CHILD_FORBIDDEN = GUEST_FORBIDDEN + [
    "weather", "convert", "search_internet", "news",
    "food_order", "shopping_add", "shopping_list",
    "note_add", "note_list", "reminder_list",
    "calendar", "eco_report", "trends",
]


# ═══════════════════════════════════════════════════════════════
# Класс системы доступа
# ═══════════════════════════════════════════════════════════════

class AccessControl:
    def __init__(self, profiles=None):
        self.profiles = profiles
        self._tiers = dict(TIERS)
        self._intent_tiers = dict(INTENT_TIERS)
        self._config = {}
        self._load()

    def _load(self):
        p = Path(ACCESS_FILE)
        if p.exists():
            try:
                self._config = json.loads(p.read_text())
                # Применяем пользовательские настройки
                if "intent_tiers" in self._config:
                    self._intent_tiers.update(self._config["intent_tiers"])
            except Exception:
                pass

    def save(self):
        Path(ACCESS_FILE).write_text(json.dumps(self._config, ensure_ascii=False, indent=2))

    # ─── Определение уровня пользователя ───────────────────

    def get_user_tier(self, user_name: str = "") -> int:
        """Определяет уровень доступа пользователя.

        Порядок:
          1. Если профиль "guest" → Tier 3
          2. Если профиль "child" → Tier 4
          3. По умолчанию: владелец (Tier 0)
        """
        if not self.profiles:
            return 0

        profile = self.profiles.get_profile()
        name = profile.get("name", "").lower()

        if profile.get("guest_mode") or name == "guest":
            return 3
        if name == "child":
            return 4

        # Если имя пользователя известно — тир 1
        if user_name and len(user_name) > 1:
            return 1
        return 0

    def can(self, intent: str, tier: int = None) -> bool:
        """Проверяет, доступен ли интент пользователю с данным уровнем."""
        if tier is None:
            # Берём из контекста
            return True  # В executor будет проверяться явно

        required = self._intent_tiers.get(intent, 0)
        return tier <= required

    def get_required_tier(self, intent: str) -> int:
        return self._intent_tiers.get(intent, 0)

    def check_intent(self, intent: str, user_tier: int) -> tuple[bool, str]:
        """Проверяет интент. Возвращает (разрешено, причина_отказа)."""
        required = self._intent_tiers.get(intent, 0)
        if user_tier <= required:
            return True, ""
        # Причина
        tier_name = self._tiers.get(user_tier, {}).get("name", "Неизвестный")
        return False, f"❌ {tier_name}: команда «{intent}» недоступна."

    # ─── Тиры и описание ────────────────────────────────────

    def describe_tier(self, tier: int) -> str:
        info = self._tiers.get(tier)
        if not info:
            return f"Уровень {tier}: неизвестный."
        name = LEVEL_NAMES.get(tier, info["name"])
        return (f"{info['icon']} {name}: {info['description']}\n"
                f"  Можно: {info['can']}\n"
                f"  Нельзя: {info['cannot']}")

    def list_tiers(self) -> str:
        lines = ["📋 Уровни доступа Нора:"]
        for t in sorted(self._tiers):
            info = self._tiers[t]
            name = LEVEL_NAMES.get(t, info["name"])
            lines.append("")
            lines.append(f"  {info['icon']} {name} — {info['description']}")
            lines.append(f"    ✅ {info['can']}")
            lines.append(f"    ❌ {info['cannot']}")
        return "\n".join(lines)

    def what_can_i_do(self, user_tier: int) -> str:
        """Что может пользователь данного уровня."""
        allowed = [intent for intent, req in self._intent_tiers.items()
                   if user_tier <= req]
        if not allowed:
            return "Нет доступных команд."

        # user_info раньше не определялся — команда «что я могу» падала
        # с NameError на первой же строке вывода.
        user_info = self._tiers.get(user_tier, {})

        # Группировка
        groups = {
            "Время": ["time", "date"],
            "Погода": ["weather"],
            "Новости": ["news"],
            "Конвертация": ["convert"],
            "Развлечения": ["joke", "tell_something", "interesting_fact",
                          "daily_advice", "tell_story", "dream", "dream_list",
                          "motivation", "good_job"],
            "Музыка": ["music_play", "sound_play", "sound_list"],
            "Дом": ["smart_home_light", "smart_home_climate", "clean_home",
                  "atmosphere", "night_mode", "morning_routine"],
            "Умный дом": ["patrol", "eco_report", "eco_toggle"],
            "Задачи": ["timer_set", "timer_list", "reminder_list",
                     "shopping_list", "shopping_add", "note_add", "note_list"],
            "Еда": ["food_order"],
            "Информация": ["system_status", "skills", "where_am_i",
                         "lang_status", "rooms_status", "self_test"],
            "Настройки": ["backup", "update_check", "automation_add",
                        "profiles", "circadian", "emergency"],
        }

        lines = [f"Ваш уровень: {user_info.get('icon', '')} {LEVEL_NAMES.get(user_tier, user_info.get('name', ''))}"]
        lines.append(user_info.get('description', ''))
        lines.append("")

        for group_name, intents in groups.items():
            available = [i for i in intents if i in allowed]
            if available:
                lines.append(f"  {group_name}: {', '.join(sorted(set(available)))}")

        lines.append("")
        lines.append("Спросите «уровни доступа» для полного списка.")
        return "\n".join(lines)

    # ─── Режим гостя / ребёнка ──────────────────────────────

    def guest_restrictions(self) -> list[str]:
        return GUEST_FORBIDDEN

    def child_restrictions(self) -> list[str]:
        return CHILD_FORBIDDEN

    def is_forbidden_for(self, intent: str, user_tier: int) -> bool:
        if user_tier <= 1:
            return False
        if user_tier >= 3:
            forbidden = GUEST_FORBIDDEN if user_tier == 3 else CHILD_FORBIDDEN
            return intent in forbidden
        return False
