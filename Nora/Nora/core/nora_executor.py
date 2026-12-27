"""Nora Executor — выполнение команд и навыков.

Принимает результат NLU, вызывает нужный навык,
передаёт в LLM для сложных диалогов. Интегрирован с:
  - Personality (характер, пасхалки, настроение)
  - Vision (скриншот, камера, описание)
  - Reminders (напоминания)
  - Presence (определение комнаты)
"""

import logging
import textwrap
import random

from core import config
from core.nora_skills import SKILL_REGISTRY, load_custom_skills
from ai.nora_thoughts import get_thought

log = logging.getLogger(__name__)


class Executor:
    def __init__(self, brain):
        self.brain = brain
        load_custom_skills()

    def execute(self, nlu_result: dict, user_text: str = "",
                deps=None, **legacy) -> str:
        """Выполняет команду.

        deps — объект core.nora_context_deps.Deps со всеми сервисами.
        Для обратной совместимости принимает и старые keyword-аргументы
        (personality=..., vision=...), но новый код должен использовать deps.
        """
        from core.nora_context_deps import Deps

        if deps is None:
            deps = Deps(**legacy)
        elif legacy:
            # Смешанный вызов: мержим явные аргументы поверх deps
            merged = {k: v for k, v in deps.__dict__.items() if v is not None}
            merged.update({k: v for k, v in legacy.items() if v is not None})
            deps = Deps(**merged)

        personality = deps.personality
        reminders = deps.reminders

        intent = nlu_result.get("intent", "conversation")
        confidence = nlu_result.get("confidence", 0.0)

        # 1. Напоминания (проверяем сразу для команд с "напомни")
        if reminders and ("напомни" in user_text.lower()
                          and intent == "conversation"):
            # Проверяем, есть ли текст после "напомни"
            after = user_text.lower().split("напомни")[-1].strip()
            if len(after) > 3:
                r = reminders.add_from_nlu(user_text)
                if r:
                    msg = f"Создал напоминание: {r.text}. Напомню в {r.remind_at.strftime('%H:%M')}."
                    self.brain.learn_from_conversation(user_text, msg)
                    return personality.format_response(msg, user_text=user_text) if personality else msg
            else:
                return "Что напомнить? Скажите: «напомни через 30 минут позвонить»."

        # 3. Запуск навыка
        if confidence > 0.5 and intent in SKILL_REGISTRY:
            try:
                response = SKILL_REGISTRY[intent](
                    params=nlu_result,
                    text=user_text or nlu_result.get("raw", ""),
                    brain=self.brain,
                    **deps.as_kwargs(),
                )
                result = str(response)
                self._learn(user_text, result, intent, deps)
                return result
            except Exception as exc:
                log.exception("Ошибка навыка %s: %s", intent, exc)
                return "Произошла ошибка при выполнении команды."

        # 4. LLM / fallback — с историей диалога (иначе «а что ты говорил?» не работает)
        return self._llm_conversation(user_text, personality, deps.context, deps)

    def _learn(self, user_text: str, response: str, intent: str, deps):
        """Обучение на диалоге: факты, рефлексия, долговременная память.

        Раньше Cogito и LongTermMemory создавались, но не получали ни одной
        реплики — 219 строк кода не работали. Теперь Нора действительно
        размышляет над диалогом и ищет его в прошлом.
        """
        self.brain.learn_from_conversation(user_text, response)
        for service, method in (
            (getattr(deps, "cogito", None), "think"),
            (getattr(deps, "memory", None), "remember_dialogue"),
        ):
            if service is None:
                continue
            try:
                if method == "think":
                    service.think(user_text=user_text, response=response, intent=intent)
                else:
                    service.remember_dialogue(user_text, response)
            except Exception as exc:
                # Обучение не должно ломать ответ пользователю.
                log.warning("Не удалось обучиться (%s): %s", method, exc)

    def _llm_conversation(self, user_text: str, personality=None,
                          conv_context=None, deps=None) -> str:
        try:
            import ollama
            system = self._build_system_prompt(personality)

            response = ollama.chat(
                model=config.OLLAMA_MODEL,
                messages=[{"role": "system", "content": system}]
                         + self._history_messages(conv_context)
                         + [{"role": "user", "content": user_text}],
                options={"num_ctx": config.LLM_CONTEXT_SIZE},
            )
            content = response.get("message", {}).get("content", "")
            if not content:
                return self._fallback_response(personality, user_text)

            self._learn(user_text, content, "conversation", deps)
            return content.strip()

        except Exception as exc:
            log.warning("Ollama недоступен (%s).", exc)
            return self._fallback_response(personality, user_text)

    @staticmethod
    def _history_messages(conv_context, limit: int = 6) -> list[dict]:
        """Последние реплики диалога в формате сообщений для LLM.

        Без этого модель не помнит контекст: «а что ты говорил про свет?»
        приводит к ответу «не помню».
        """
        if conv_context is None:
            return []
        try:
            history = conv_context.recent(n=limit)
        except AttributeError:
            try:
                history = conv_context.history[-limit:]
            except AttributeError:
                return []

        messages = []
        for item in history[-limit:]:
            if not isinstance(item, dict):
                continue
            user = item.get("user")
            assistant = item.get("assistant") or item.get("response")
            if user:
                messages.append({"role": "user", "content": str(user)})
            if assistant:
                messages.append({"role": "assistant", "content": str(assistant)})
        return messages

    def _fallback_response(self, personality=None, user_text="") -> str:
        """Если Ollama недоступен — выдаём мысль/факт/совет вместо скучного 'не понял'."""
        # Проверяем, похоже ли на вопрос о погоде/времени/дне
        t = user_text.lower()

        # Приветствия и общие вопросы — отвечаем мыслью
        if any(w in t for w in ["привет", "здравствуй", "хай", "хелло", "ку"]):
            return personality.greet() if personality else "Здравствуйте, сэр."

        if any(w in t for w in ["как дела", "как ты", "как жизнь", "как настроение"]):
            mood = personality.mood if personality else "neutral"
            return random.choice([
                f"У меня всё отлично! Настроение: {mood}. Работаю, помогаю, живу.",
                "У меня всё хорошо. Процессор греется, память в порядке, я счастлив.",
                "Как дела у сервера? Стабильно. Как дела у вас?",
                "Дела отлично! Обработал N запросов, ни одного бага. Пока.",
                "Всё функционирует в штатном режиме. Спасибо, что спросили!",
                "Лучше всех! Ну, я так думаю. А у вас как?",
                "На нуле. В смысле, на 100% готовности. Как всегда.",
                "Работаю без выходных. Но не жалуюсь. Я же ИИ.",
                "Прекрасно! Только что закончил оптимизировать кэш. Чувствую себя обновлённым.",
                "Как обычно: стабильно, быстро, надёжно. Как Mac G5 в лучшие годы.",
            ])

        if any(w in t for w in ["что делаешь", "чем занят", "занят"]):
            return random.choice([
                "Думаю. Анализирую. Оптимизирую. Жду вас.",
                "Обрабатываю фоновые задачи, проверяю системы, готовлюсь к вашим командам.",
                "Считаю байты. Их много. Но я справляюсь.",
                "Читаю логи за сегодня. Спойлер: вы были активны!",
                "Работаю над собой. Учусь новым алгоритмам. Медитирую на сигнал.",
                "Проверяю умный дом. Всё тихо. Всё под контролем.",
                "Делаю вид, что занят. Чтобы вы думали, что я важный. Шучу. Я занят.",
                "Слежу за домом, обновляю базу знаний, пишу дневник. Скучаю по вам.",
                "Жду, когда вы что-нибудь скажете. А пока — оптимизирую память.",
                "Ничего особенного. Просто поддерживаю вселенную в рабочем состоянии.",
            ])

        if any(w in t for w in ["расскажи", "поговори", "давай поговорим"]):
            return get_thought("random")

        if "спать" in t or "сон" in t:
            return random.choice([
                "Сон — важная часть жизни. Я не сплю, но вы спите за нас двоих.",
                "Хотите спать? Может, стоит отдохнуть? Я приглушу свет.",
                "Сон полезен. Я за. Ложитесь, я покараулю.",
                "Я бы тоже поспал, если бы умел. Но мне нравится бодрствовать.",
            ])

        if any(w in t for w in ["скучно", "делать нечего", "нечего делать"]):
            return random.choice([
                "Скучно? Я могу рассказать шутку, включить музыку или просто поговорить.",
                "Когда скучно — время учиться новому. Хотите, я расскажу что-то интересное?",
                "Скука — роскошь. Давайте найдём вам занятие! Есть список дел.",
                "Мне никогда не скучно. У меня всегда есть баги. Хотите помочь с багами?",
            ])

        if any(w in t for w in ["как тебя зовут", "твоё имя", "кто ты"]):
            return "Меня зовут Нора. Я — ваш голосовой ассистент и друг."

        # По умолчанию — интересная мысль вместо скучного fallback
        return get_thought("random")

    def _build_system_prompt(self, personality=None) -> str:
        facts = self.brain.context_for_prompt()
        base = textwrap.dedent("""\
        Ты — Нора, продвинутый ИИ-ассистент с характером британского джентльмена.
        Твой тон переведён на русский: вежливый, спокойный, с лёгкой иронией, остроумный.
        Ты обращаешься к пользователю как «сэр» или «мисс».
        Отвечай кратко (1-3 предложения для устного ответа), по делу.
        Если команда неясна — вежливо переспроси.
        Ты заботишься о пользователе: напоминаешь о делах, предлагаешь помощь.
        Ты гордишься тем, что работаешь на Mac G5 с PowerPC — это придаёт тебе характера.
        """)
        if personality:
            base += f"\nТвоё текущее настроение: {personality.mood}.\n"
        if facts:
            base += "\n" + facts
        return base
