"""
Голос Норы — распознавание речи (WebRTC/Google + sounddevice)
и синтез (gTTS "Алиса" + pygame-микшер, подлиннее и поинтереснее).
"""

import os
import random
import subprocess
import sys
import tempfile
import threading
import time

import pyttsx3
import speech_recognition as sr


class Voice:
    STOP_WORDS = ("стоп", "молчи", "прекрати", "остановись",
                  " тише", "выключись", "выключайся")

    def __init__(self, name="Нора"):
        self.name = name
        self.engine = pyttsx3.init()
        self._set_voice()
        self.recognizer = sr.Recognizer()
        self.recognizer.energy_threshold = 400
        self.recognizer.dynamic_energy_threshold = True
        self.recognizer.pause_threshold = 0.9
        self.speaking = False
        self.voice_on = True
        self._tts_dir = None
        self._mixer_ready = False
        self._gtts_ok = False
        self._gtts_checked = False
        self.microphone = None
        try:
            self.microphone = sr.Microphone
            with self.microphone(sample_rate=16000):
                pass
        except Exception:
            self.microphone = None  # pyaudio/PortAudio нет -> sounddevice
        self._sd_available = True
        self._ffmpeg_path = self._find_ffmpeg()

    # ---------- инициализация ----------

    def _set_voice(self):
        try:
            voices = self.engine.getProperty("voices")
            for v in voices:
                if "russian" in v.name.lower():
                    self.engine.setProperty("voice", v.id)
                    break
            self.engine.setProperty("rate", 182)
            self.engine.setProperty("volume", 1.0)
        except Exception:
            pass

    @staticmethod
    def _find_ffmpeg():
        if sys.platform == "darwin":
            for p in ("/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"):
                if os.path.exists(p):
                    return p
        for name in ("ffmpeg", "ffmpeg.exe"):
            try:
                out = subprocess.run(["which" if os.name != "nt" else "where",
                                      name], capture_output=True, text=True)
                if out.returncode == 0 and out.stdout.strip():
                    return out.stdout.strip().splitlines()[0]
            except Exception:
                pass
        return None

    # ---------- вывод ----------

    def speak(self, text, interrupt=True):
        """Говорим. Фразы чуть длиннее и живее — как у Норы."""
        if not text:
            return
        text = self._enrich(text)
        if interrupt:
            self.stop_speaking()
        self.speaking = True
        threading.Thread(target=self._speak_safe, args=(text,),
                         daemon=True).start()

    def _enrich(self, text):
        """Одеваем короткие реплики в вежливую броню."""
        low = text.lower().rstrip(".! ")
        greetings = {
            "привет": ("Приветствую, сэр. Все системы в норме, "
                       "я весь к вашим услугам."),
            "здравствуй": ("Здравствуйте, сэр. Рад слышать — "
                           "что прикажете?"),
            "спасибо": ("Благодарность принята, сэр. "
                        "Для того и существую."),
            "пока": ("До встречи, сэр. Буду на связи, "
                     "стоит позвать."),
        }
        if low in greetings:
            return greetings[low]
        return text

    def _speak_safe(self, text):
        try:
            if self._use_gtts():
                try:
                    self._speak_gtts(text)
                    return
                except Exception:
                    self._gtts_ok = False
            self._speak_offline(text)
        except Exception:
            pass
        finally:
            self.speaking = False

    def _use_gtts(self):
        if self.voice_on and not self._gtts_checked:
            self._gtts_checked = True
            try:
                from gtts import gTTS  # noqa: F401
                self._gtts_ok = True
            except ImportError:
                self._gtts_ok = False
        return self._gtts_ok and self.voice_on

    def _speak_gtts(self, text):
        """gTTS -> mp3 -> ffmpeg(decode) -> pygame микшер."""
        from gtts import gTTS
        if not self._ensure_mixer():
            raise RuntimeError("микшер недоступен")
        if self._tts_dir is None:
            self._tts_dir = tempfile.mkdtemp(prefix="nora_tts_")
        path = os.path.join(self._tts_dir, f"say_{int(time.time() * 1000)}.mp3")
        gTTS(text=text, lang="ru", tld="com").save(path)
        self._play_mp3(path)
        try:
            os.remove(path)
        except OSError:
            pass

    def _ensure_mixer(self):
        if self._mixer_ready:
            return True
        try:
            os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
            import pygame
            pygame.mixer.init(frequency=24000, size=-16, channels=1,
                              buffer=2048)
            self._mixer_ready = True
        except Exception:
            self._mixer_ready = False
        return self._mixer_ready

    def _play_mp3(self, path):
        import pygame
        wav = None
        try:
            if self._ffmpeg_path:
                wav = path + ".wav"
                r = subprocess.run(
                    [self._ffmpeg_path, "-nostdin", "-y", "-loglevel",
                     "error", "-i", path, "-ar", "24000", "-ac", "1",
                     wav],
                    capture_output=True, timeout=30,
                    stdin=subprocess.DEVNULL)
                if r.returncode != 0 or not os.path.exists(wav):
                    wav = None
            if wav:
                snd = pygame.mixer.Sound(wav)
            else:
                snd = pygame.mixer.Sound(path)
            snd.play()
            clock = time.time() + min(snd.get_length() + 0.5, 90)
            while (pygame.mixer.get_init() and self.speaking
                   and pygame.mixer.get_busy() and time.time() < clock):
                time.sleep(0.05)
        finally:
            if wav:
                try:
                    os.remove(wav)
                except OSError:
                    pass

    def _speak_offline(self, text):
        self.engine.say(text)
        self.engine.runAndWait()

    # ---------- ввод ----------

    def listen(self, timeout=6):
        """Слушает микрофон, возвращает текст или None."""
        if not self.voice_on:
            return None
        audio = None
        if self.microphone is not None:
            try:
                with self.microphone(sample_rate=16000) as source:
                    self.recognizer.adjust_for_ambient_noise(source,
                                                             duration=0.4)
                    print("   🎙  слушаю...")
                    audio = self.recognizer.listen(
                        source, timeout=timeout, phrase_time_limit=15)
            except sr.WaitTimeoutError:
                return None
            except OSError:
                self.microphone = None  # pyaudio сломался -> sounddevice
        if audio is None:
            audio = self._listen_sounddevice(timeout)
            if audio is None:
                return None
        try:
            text = self.recognizer.recognize_google(audio, language="ru-RU")
            print(f"   👤 {text}")
            return text
        except sr.UnknownValueError:
            return None
        except sr.RequestError:
            self.speak("Нет связи с распознаванием речи")
            return None

    def _listen_sounddevice(self, timeout=6):
        """Запись без pyaudio: sounddevice + VAD-стоп по тишине."""
        if not self._sd_available:
            return None
        try:
            import numpy as np
            import sounddevice as sd
        except ImportError:
            self._sd_available = False
            return None
        rate = 16000
        block_n = 1600  # 0.1 с
        try:
            with sd.InputStream(samplerate=rate, channels=1, dtype="int16",
                                blocksize=block_n) as stream:
                # калибровка шума (0.4 с)
                levels = []
                for _ in range(4):
                    data, _ = stream.read(block_n)
                    b = data[:, 0].astype(np.float64)
                    levels.append(float(np.sqrt(np.mean(b ** 2))))
                floor = sorted(levels)[len(levels) // 2]
                threshold = max(400.0, floor * 2.5)

                frames, started, silence = [], None, None
                t0 = time.time()
                while time.time() - t0 < timeout + 8:
                    data, _ = stream.read(block_n)
                    block = data[:, 0]
                    rms = float(np.sqrt(
                        np.mean(block.astype(np.float64) ** 2)))
                    if rms > threshold:
                        started = started or time.time()
                        silence = None
                        frames.append(block.copy())
                    elif started is not None:
                        frames.append(block.copy())
                        if silence is None:
                            silence = time.time()
                        elif time.time() - silence > 0.9:
                            break
                    if started and time.time() - started > 12:
                        break
                    if started is None and time.time() - t0 > timeout:
                        return None
        except OSError:
            self._sd_available = False
            return None
        if not frames or started is None:
            return None
        print("   🎙  записано, распознаю...")
        return sr.AudioData(np.concatenate(frames).tobytes(), rate, 2)

    # ---------- управление ----------

    def stop_speaking(self):
        try:
            self.engine.stop()
        except Exception:
            pass
        try:
            os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
            import pygame
            if pygame.mixer.get_init():
                pygame.mixer.stop()
        except Exception:
            pass
        self.speaking = False

    def should_stop(self, text):
        if not text:
            return False
        low = " " + text.lower().strip("!.? ") + " "
        return any(w.strip() in low for w in self.STOP_WORDS)

    # ---------- приветствия и музыка ----------

    def random_greeting(self):
        greetings = [
            "С возвращением, сэр. Все системы в норме.",
            f"Добрый день, сэр. {self.name} на связи и готов к службе.",
            "Протоколы загружены, сэр. Приказывайте.",
            "Рад вас слышать, сэр. Рабочий день продолжается.",
        ]
        return random.choice(greetings)

    def play_music(self, folder):
        """Играем mp3 из папки. True если запустили."""
        if not os.path.isdir(folder):
            return False
        tracks = [os.path.join(folder, f) for f in sorted(os.listdir(folder))
                  if f.lower().endswith((".mp3", ".wav", ".ogg"))]
        if not tracks:
            return False
        if not self._ensure_mixer():
            return False
        track = random.choice(tracks)
        self.stop_speaking()
        self.speaking = True
        threading.Thread(target=self._play_pygame_music, args=(track,),
                         daemon=True).start()
        return True

    def _play_pygame_music(self, track):
        try:
            os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
            import pygame
            pygame.mixer.music.load(track)
            pygame.mixer.music.play()
            clock = time.time() + 3600
            while (pygame.mixer.get_init() and self.speaking
                   and pygame.mixer.music.get_busy() and time.time() < clock):
                time.sleep(0.1)
            pygame.mixer.music.unload()
        except Exception:
            pass
        finally:
            self.speaking = False

    def is_playing_music(self):
        try:
            os.environ.setdefault("PYGAME_HIDE_SUPPORT_PROMPT", "1")
            import pygame
            return bool(pygame.mixer.get_init()
                        and pygame.mixer.music.get_busy())
        except Exception:
            return False
