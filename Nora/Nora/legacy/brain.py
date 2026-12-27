"""
Мозг Норы — распознавание намерений, действия, характер.
"""

import datetime
import json
import os
import platform
import random
import re
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import webbrowser

try:
    import psutil
except ImportError:
    psutil = None

from voice import Voice

APP_NAMES = {
    "хром": "Google Chrome", "гугл хром": "Google Chrome",
    "сафари": "Safari", "браузер": "Safari",
    "терминал": "Terminal", "консоль": "Terminal",
    "блокнот": "TextEdit", "текст": "TextEdit", "текстедит": "TextEdit",
    "маил": "Mail", "почта": "Mail",
    "музыка": "Music", "айтунс": "Music", "спотифай": "Spotify",
    "настройки": "System Settings", "параметры": "System Settings",
    "файлы": "Finder", "финдер": "Finder",
    "калькулятор": "Calculator",
    "ворд": "Microsoft Word", "ексель": "Microsoft Excel",
    "фотошоп": "Adobe Photoshop",
    "скайп": "Skype", "тг": "Telegram", "телеграм": "Telegram",
    "дискорд": "Discord", "вотсап": "WhatsApp",
    "безопасность": "SecuritySpy",
}

WEBSITES = {
    "ютуб": "https://www.youtube.com", "youtube": "https://www.youtube.com",
    "гугл": "https://www.google.com", "google": "https://www.google.com",
    "вики": "https://ru.wikipedia.org", "википедия": "https://ru.wikipedia.org",
    "авито": "https://www.avito.ru",
    "хабр": "https://habr.com",
    "гитхаб": "https://github.com",
    "телеграм веб": "https://web.telegram.org",
    "нетфликс": "https://www.netflix.com",
    "вк": "https://vk.com", "вконтакте": "https://vk.com",
    "стим": "https://store.steampowered.com",
}

MUSIC_FOLDER = os.path.expanduser("~/Music/Nora")
NOTES_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          "notes.txt")

STOP_WORDS = ("стоп", "молчи", "прекрати", "остановись", "тише",
              "выключись", "выключайся")


class Brain:
    def __init__(self):
        self.voice = Voice()
        self.name = "Нора"
        self.user = "сэр"
        self.mode = "work"          # work | relax
        self.mic_enabled = True
        self.start_time = datetime.datetime.now()
        self.notes = self._load_notes()
        self.reminders = []
        self._weather_cache = None
        self._weather_time = 0

    # ==================== обработка ====================

    def process(self, text):
        if not text:
            return None
        low = text.lower().strip("!.?, ")
        clean = re.sub(r"\b(нора|норы)\b", "", low)
        clean = clean.replace("скажи", "").replace("пожалуйста", "")
        clean = clean.strip()

        # стоп-слова в любой фразе
        if any(w in low for w in STOP_WORDS):
            self.voice.stop_speaking()
            return "Слушаюсь, сэр."

        if not clean and any(w in low for w in ("привет", "здравств")):
            return self.voice.random_greeting()

        handlers = [
            self._h_time, self._h_date, self._h_weather, self._h_open,
            self._h_close, self._h_site, self._h_youtube, self._h_search,
            self._h_note, self._h_notes, self._h_remind, self._h_reminders,
            self._h_timer, self._h_music, self._h_volume, self._h_system,
            self._h_battery, self._h_ip, self._h_screenshot, self._h_lock,
            self._h_shutdown, self._h_mode, self._h_mic,
            self._h_joke, self._h_help, self._h_about, self._h_thanks,
            self._h_greeting, self._h_howareyou, self._h_who,
        ]
        for h in handlers:
            answer = h(low, clean)
            if answer:
                return answer

        if len(clean) > 2:
            return self._fallback(clean)
        return None

    # ==================== время и дата ====================

    def _h_time(self, low, t):
        if any(w in low for w in ("который час", "сколько времени",
                                  "сколько час", "которой час")):
            now = datetime.datetime.now()
            h = now.hour % 10
            dial = {1: "час", 2: "часа", 3: "часа", 4: "часа"}
            word = dial.get(h, "часов")
            return f"Сейчас {now.hour} {word} {now.minute} минут, сэр."
        return None

    def _h_date(self, low, t):
        if any(w in low for w in ("какое число", "какой сегодня день",
                                  "какой день недели", "сегодня число")):
            days = {0: "понедельник", 1: "вторник", 2: "среда",
                    3: "четверг", 4: "пятница", 5: "суббота",
                    6: "воскресенье"}
            months = ["января", "февраля", "марта", "апреля", "мая", "июня",
                      "июля", "августа", "сентября", "октября", "ноября",
                      "декабря"]
            now = datetime.datetime.now()
            return (f"Сегодня {now.day} {months[now.month - 1]}, "
                    f"{days[now.weekday()]}, сэр.")
        return None

    # ==================== погода ====================

    def _geo(self):
        try:
            req = urllib.request.Request(
                "http://ip-api.com/json/?fields=status,lat,lon,city",
                headers={"User-Agent": "nora"})
            with urllib.request.urlopen(req, timeout=5) as r:
                d = json.loads(r.read().decode())
            if d.get("status") == "SUCCESS":
                return d["lat"], d["lon"], d.get("city", "вашем городе")
        except Exception:
            pass
        return 55.75, 37.62, "вашем городе"

    def _h_weather(self, low, t):
        if "погод" not in low:
            return None
        if time.time() - self._weather_time > 600 or not self._weather_cache:
            lat, lon, city = self._geo()
            try:
                url = (f"https://api.open-meteo.com/v1/forecast"
                       f"?latitude={lat}&longitude={lon}"
                       f"&current=temperature_2m,wind_speed_10m,"
                       f"relative_humidity_2m&wind_speed_unit=ms")
                with urllib.request.urlopen(url, timeout=8) as r:
                    d = json.loads(r.read().decode())
                cur = d["current"]
                self._weather_cache = {
                    "t": cur["temperature_2m"], "w": cur["wind_speed_10m"],
                    "h": cur["relative_humidity_2m"], "city": city}
                self._weather_time = time.time()
            except Exception:
                return "Канал метеосвязи недоступен, сэр. Попробуйте позже."
        c = self._weather_cache
        feels = ("приятная" if 15 <= c["t"] <= 25 else
                 "теплая" if c["t"] > 25 else
                 "прохладная" if c["t"] > 5 else "морозная")
        return (f"Погода в {c['city']}: {round(c['t'])} градусов, "
                f"ветер {round(c['w'])} метров в секунду, "
                f"влажность {round(c['h'])} процентов. Погода {feels}.")

    # ==================== приложения ====================

    def _h_open(self, low, t):
        m = re.search(r"\b(?:открой|запусти|включи|запусти мне)\s+(.+)", t)
        if not m:
            return None
        what = m.group(1).strip("!.? ")
        if any(w in what for w in ("музык", "песн", "трек")):
            return None  # это к _h_music
        for key, app in APP_NAMES.items():
            if key in what:
                return self._launch(app)
        if ".app" in what:
            return self._launch(what)
        return None

    def _launch(self, app):
        if sys.platform == "darwin":
            r = subprocess.run(["osascript", "-e",
                                f'tell application "{app}" to activate'],
                               capture_output=True)
            if r.returncode == 0:
                return random.choice([
                    f"{app} запущен, сэр.",
                    f"Как вы изволили пожелать — {app} открыт.",
                    f"{app} к вашим услугам, сэр.",
                ])
            if self._app_exists(app):
                subprocess.run(["open", "-a", app], capture_output=True)
                return f"Пытаюсь открыть {app}, сэр."
            return f"{app} не обнаружен на этом борту, сэр. Проверьте название."
        elif os.name == "nt":
            try:
                os.startfile(app)  # type: ignore[attr-defined]
                return f"{app} запущен, сэр."
            except Exception:
                return f"Не могу запустить {app} на Windows, сэр."
        else:
            r = subprocess.run(["xdg-open", app.lower().replace(" ", "-")],
                               capture_output=True)
            return (f"Запускаю {app}." if r.returncode == 0
                    else f"{app} не найден, сэр.")

    @staticmethod
    def _app_exists(app):
        import glob
        pats = [f"/Applications/{app}.app",
                f"/Applications/Utilities/{app}.app",
                os.path.expanduser(f"~/Applications/{app}.app")]
        return any(glob.glob(p) for p in pats)

    def _h_close(self, low, t):
        m = re.search(r"\b(?:закрой|закрыть|выключи|останови)\s+(.+)", t)
        if not m or any(w in t for w in ("комп", "машина", "систем")):
            return None
        what = m.group(1).strip("!.? ")
        for key, app in APP_NAMES.items():
            if key in what:
                if sys.platform == "darwin":
                    r = subprocess.run(
                        ["osascript", "-e",
                         f'tell application "{app}" to quit'],
                        capture_output=True)
                else:
                    r = subprocess.run(["pkill", "-f", app.lower()],
                                       capture_output=True)
                if r.returncode == 0:
                    return f"{app} закрыт, сэр."
                return f"Не удалось закрыть {app}, сэр."
        return None

    # ==================== сайты ====================

    def _h_site(self, low, t):
        if not any(w in t for w in ("открой", "зайди", "заходи", "сайт")):
            return None
        for key, url in WEBSITES.items():
            if key in t:
                return self._open_url(url, key)
        return None

    def _open_url(self, url, name):
        if not webbrowser.open(url):
            if sys.platform == "darwin":
                subprocess.run(["open", url], capture_output=True)
            elif os.name == "nt":
                os.startfile(url)  # type: ignore[attr-defined]
            else:
                subprocess.run(["xdg-open", url], capture_output=True)
        return random.choice([
            f"Открываю {name}, сэр.",
            f"{name.capitalize()} — как вы и велели.",
            f"Пожалуйста, {name}. Наслаждайтесь.",
        ])

    # ==================== поиск ====================

    def _h_youtube(self, low, t):
        m = re.search(r"\b(?:включи|найди|поставь)\s+(.+?)\s+на ютуб", t)
        if not m:
            return None
        q = m.group(1).strip("!.? ")
        url = ("https://www.youtube.com/results?search_query="
               + urllib.parse.quote(q))
        self._open_url(url, "ютуб")
        return f"Ищу на ютубе: {q}."

    def _h_search(self, low, t):
        m = re.search(r"\b(?:найди в интернете|погугли|поищи|ищи|найди)"
                      r"\s+(.+)", t)
        if not m:
            return None
        q = m.group(1).strip("!.? ")
        q = re.sub(r"\bв интернете\b|\bв гугле\b", "", q).strip()
        if len(q) > 2:
            url = ("https://www.google.com/search?q="
                   + urllib.parse.quote(q))
            self._open_url(url, "поиск")
            return f"Ищу в интернете: {q}."
        return None

    # ==================== заметки ====================

    def _load_notes(self):
        try:
            with open(NOTES_FILE, "r", encoding="utf-8") as f:
                return [l.strip() for l in f if l.strip()]
        except Exception:
            return []

    def _h_note(self, low, t):
        m = re.search(r"\b(?:запомни|запиши|заметка)\s*[:\s]?\s+(.+)", t)
        if not m:
            return None
        note = m.group(1).strip("!.? ")
        self.notes.append(note)
        try:
            with open(NOTES_FILE, "a", encoding="utf-8") as f:
                f.write(note + "\n")
        except Exception:
            pass
        return f"Записал в блокнот: {note}. Не забуду, сэр."

    def _h_notes(self, low, t):
        if not any(w in low for w in ("мои заметки", "что записано",
                                      "список заметок")):
            return None
        if not self.notes:
            return "Блокнот пуст, сэр."
        return "Ваши заметки: " + ". ".join(self.notes[-5:]) + "."

    # ==================== напоминания и таймер ====================

    def _h_remind(self, low, t):
        m = re.search(r"\b(?:напомни|напоминание)\s+(?:через\s+)?(.+)", t)
        if not m:
            return None
        raw = m.group(1).strip("!.? ")
        mnum = re.search(r"(\d+)\s*(минут|мин|часов|часа|час|секунд|сек)\b",
                         raw)
        if mnum:
            n, unit = int(mnum.group(1)), mnum.group(2)
            secs = (n * 60 if "мин" in unit or unit == "м"
                    else n * 3600 if "час" in unit else n)
            what = raw[mnum.end():].strip() or "дело"
            self._add_timer(secs, f"Напоминание, сэр: {what}")
            unit_word = ("минут" if "мин" in unit
                         else "часов" if "час" in unit else "секунд")
            return f"Напомню через {n} {unit_word}: {what}."
        self.reminders.append(raw)
        return f"Добавил в напоминания: {raw}."

    def _h_reminders(self, low, t):
        if not any(w in low for w in ("мои напоминания",
                                      "список напоминаний")):
            return None
        if not self.reminders:
            return "Список напоминаний чист, сэр."
        return "Напоминания: " + ". ".join(self.reminders) + "."

    def _add_timer(self, secs, message):
        def fire():
            time.sleep(secs)
            self.voice.speak(message)

        threading.Thread(target=fire, daemon=True).start()

    def _h_timer(self, low, t):
        m = re.search(r"\bтаймер\s+(\d+)\s*(секунд|сек|минут|мин|часов|часа)"
                      r"?\b", t)
        if not m:
            return None
        n, unit = int(m.group(1)), m.group(2) or "минут"
        secs = n if "сек" in unit else n * 3600 if "час" in unit else n * 60
        self._add_timer(secs, f"Таймер истёк, сэр.")
        return f"Таймер заведён: {n} {unit}."

    # ==================== музыка и громкость ====================

    def _h_music(self, low, t):
        if any(w in low for w in ("стоп музыка", "музыка стоп",
                                  "выключи музыку", "останови музыку")):
            if self.voice.is_playing_music():
                self.voice.stop_speaking()
                return "Музыка остановлена, сэр."
            return None
        if any(w in low for w in ("включи музыку", "поставь музыку",
                                  "заиграй музыку", "включи трек",
                                  "включи песню", "просто музыку")):
            if self.voice.play_music(MUSIC_FOLDER):
                return random.choice([
                    "Запускаю музыку, сэр. Наслаждайтесь.",
                    "Музыкальный протокол активирован.",
                ])
            return (f"В папке {MUSIC_FOLDER} пусто, сэр. "
                    f"Закиньте туда mp3-файлы.")
        return None

    def _h_volume(self, low, t):
        if not any(w in low for w in ("громче", "прибавь", "тише", "убавь")):
            return None
        up = any(w in low for w in ("громче", "прибавь"))
        if sys.platform == "darwin":
            key = 24 if up else 23
            for _ in range(5):
                subprocess.run(["osascript", "-e",
                                f'tell application "System Events" to '
                                f'key code {key}'], capture_output=True)
        elif os.name == "nt":
            try:
                import ctypes
                vk = 0xAF if up else 0xAE
                for _ in range(8):
                    ctypes.windll.user32.keybd_event(vk, 0, 0, 0)
                    ctypes.windll.user32.keybd_event(vk, 0, 2, 0)
            except Exception:
                return "Не могу менять громкость, сэр."
        else:
            r = subprocess.run(["pactl", "set-sink-volume",
                                "@DEFAULT_SINK@",
                                "+10%" if up else "-10%"],
                               capture_output=True)
            if r.returncode != 0:
                return "Не могу менять громкость на этой системе, сэр."
        return ("Громкость прибавлена." if up
                else "Тише воды, ниже травы, сэр.")

    # ==================== система ====================

    def _h_system(self, low, t):
        if not any(w in low for w in ("система", "процессор", "память",
                                      "оперативк", "загрузка", "ресурс")):
            return None
        if psutil is None:
            return (f"Борт: {platform.system()} {platform.machine()}. "
                    f"Датчики телеметрии (psutil) не подключены.")
        cpu = psutil.cpu_percent(interval=0.3)
        mem = psutil.virtual_memory()
        disk = psutil.disk_usage("/")
        return (f"Процессор загружен на {round(cpu)} процентов, "
                f"память — на {mem.percent}, диск — на {disk.percent}. "
                f"Все системы в норме, сэр.")

    def _h_battery(self, low, t):
        if "заряд" not in low and "батаре" not in low:
            return None
        if psutil and hasattr(psutil, "sensors_battery"):
            b = psutil.sensors_battery()
            if b:
                state = "на зарядке" if b.power_plugged else "от батареи"
                return (f"Заряд {round(b.percent)} процентов, {state}, сэр.")
        try:
            out = subprocess.run(["pmset", "-g", "batt"],
                                 capture_output=True, text=True)
            if "percent" in out.stdout:
                pct = out.stdout.split("%")[0].split()[-1]
                return f"Заряд примерно {pct} процентов, сэр."
        except Exception:
            pass
        return "Батарея недоступна, сэр — видимо, вы на десктопе."

    def _h_ip(self, low, t):
        if "айпи" not in low and " ip" not in low and not low.startswith("ip"):
            return None
        try:
            import socket
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(("8.8.8.8", 80))
            local = s.getsockname()[0]
            s.close()
            req = urllib.request.Request("https://api.ipify.org?format=json",
                                         headers={"User-Agent": "nora"})
            with urllib.request.urlopen(req, timeout=5) as r:
                ext = json.loads(r.read().decode())["ip"]
            return f"Внутренний адрес {local}, внешний — {ext}."
        except Exception:
            return "Не удалось определить адреса, сэр."

    def _h_screenshot(self, low, t):
        if "скриншот" not in low and "снимок экрана" not in low:
            return None
        name = f"screenshot_{datetime.datetime.now():%Y%m%d_%H%M%S}.png"
        path = os.path.join(os.path.expanduser("~"), "Desktop", name)
        if sys.platform == "darwin":
            subprocess.run(["screencapture", "-x", path], capture_output=True)
        elif os.name == "nt":
            try:
                import pyautogui
                pyautogui.screenshot(path)
            except Exception:
                return "Нет инструмента снимка экрана, сэр."
        else:
            r = subprocess.run(["gnome-screenshot", "-f", path],
                               capture_output=True)
            if r.returncode != 0:
                subprocess.run(["import", "-window", "root", path],
                               capture_output=True)
        return f"Снимок экрана сохранён на рабочий стол: {name}."

    def _h_lock(self, low, t):
        if not any(w in low for w in ("заблокируй", "заблокировать экран")):
            return None
        if sys.platform == "darwin":
            subprocess.run(
                ["/System/Library/CoreServices/Menu Extras/User.menu/"
                 "Contents/Resources/CGSSessionScreenLock"],
                capture_output=True)
        elif os.name == "nt":
            import ctypes
            ctypes.windll.user32.LockWorkStation()
        else:
            subprocess.run(["loginctl", "lock-session"], capture_output=True)
        return "Экран заблокирован. Буду ждать вашего возвращения, сэр."

    def _h_shutdown(self, low, t):
        if not any(w in low for w in ("выключи компьютер", "выключи комп",
                                      "отключи компьютер", "заверши работу")):
            return None
        self.voice.speak("Выключаюсь. Было честью служить, сэр.")
        time.sleep(2.5)
        if sys.platform == "darwin":
            subprocess.run(
                ["osascript", "-e",
                 'tell application "System Events" to shut down'],
                capture_output=True)
        elif os.name == "nt":
            os.system("shutdown /s /t 5")
        else:
            os.system("systemctl poweroff")
        return "Компьютер выключается."

    # ==================== режимы ====================

    def _h_mode(self, low, t):
        if "рабочий режим" in low or "режим работы" in low:
            self.mode = "work"
            self.mic_enabled = True
            return "Рабочий режим активирован. Работаю и слушаю, сэр."
        if any(w in low for w in ("режим дежурства", "дежурный режим",
                                  "спящий режим")):
            self.mode = "relax"
            return ("Дежурный режим: тишина, но по зову явлюсь мгновенно.")
        if any(w in low for w in ("выключи микрофон", "не слушай меня")):
            self.mic_enabled = False
            return "Микрофон отключён. Для связи — ввод с клавиатуры."
        if any(w in low for w in ("включи микрофон", "слушай меня")):
            self.mic_enabled = True
            return "Слушаю, сэр."
        return None

    def _h_mic(self, low, t):
        if "как тебя слышно" in low or "слышишь меня" in low:
            return "Слышу отлично, сэр. Микрофон в рабочем состоянии."
        return None

    # ==================== характер ====================

    JOKES = [
        "Почему программист путает Хэллоуин и Рождество? Потому что 31 OCT равен 25 DEC.",
        "Я бы рассказал шутку про UDP, но она могла бы не дойти.",
        "В моей библиотеке есть шутка про рекурсию. И про рекурсию.",
        "Знаете, как Нора отдыхает? Он просто не отвечает на 404.",
        "Оптимист — это человек, у которого полстакана вдвое больше, чем нужно.",
    ]

    def _h_joke(self, low, t):
        if any(w in low for w in ("шутку", "пошути", "рассмеши", "анекдот")):
            return random.choice(self.JOKES)
        return None

    def _h_help(self, low, t):
        if any(w in low for w in ("помощь", "что ты умеешь", "команды",
                                  "справка")):
            return ("Протоколы, сэр: время и дата, погода, открыть или "
                    "закрыть приложение, сайты, поиск в интернете и на "
                    "ютубе, заметки, напоминания, таймер, музыка, громкость, "
                    "система, заряд, адреса, скриншот, блокировка, шутки, "
                    "режимы, выключение. Слово «стоп» прерывает меня.")
        return None

    def _h_about(self, low, t):
        if any(w in low for w in ("кто ты", "что ты такое", "о себе")):
            return ("Нора, персональный ассистент. "
                    "Слышу, говорю, помню, шучу. Служу верой и правдой.")
        return None

    def _h_thanks(self, low, t):
        if "спасибо" in low or "благодар" in low:
            return random.choice([
                "Благодарность принята, сэр.",
                "Всегда к вашим услугам.",
                "Для настоящего слуги это честь.",
            ])
        return None

    def _h_greeting(self, low, t):
        if any(w in low for w in ("привет", "здравств", "доброе утро",
                                  "добрый день", "добрый вечер")):
            return self.voice.random_greeting()
        return None

    def _h_howareyou(self, low, t):
        if any(w in low for w in ("как дела", "как ты", "как сам",
                                  "как настроение")):
            return random.choice([
                "Все системы в идеальном состоянии, сэр. А у вас?",
                "Превосходно. Процессоры поют, вентиляторы мурлычут.",
                "Живу, служу, жду ваших приказаний с достоинством.",
            ])
        return None

    def _h_who(self, low, t):
        if "кто лучший" in low:
            return "Лучший? Конечно вы, сэр. Я лишь скромная функция."
        return None

    # ==================== резерв ====================

    def _fallback(self, clean):
        url = ("https://www.google.com/search?q="
               + urllib.parse.quote(clean))
        self._open_url(url, "поиск")
        return random.choice([
            f"Такой команды в моих протоколах нет, сэр. "
            f"Ищу в интернете: {clean}.",
            f"Хм, новинка. Уточните? А пока поищу: {clean}.",
            f"Мои архивы молчат. Погуглю за нас: {clean}.",
        ])

    def wake_greeting(self):
        return self.voice.random_greeting()
