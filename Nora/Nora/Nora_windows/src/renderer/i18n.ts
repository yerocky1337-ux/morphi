import { state } from "./state";

/// Как в Норе для Mac: строки пишутся по-русски, английский — словарь «русский → English».
/// Чего нет в словаре, показывается по-русски.
const english: Record<string, string> = {
  "Ассистент": "Assistant", "Музыка": "Music", "Заметки": "Notes", "Что нового": "What's new", "Настройки": "Settings",
  "Профиль": "Profile", "Язык": "Language", "ИИ": "AI", "Оформление": "Appearance", "Помощь": "Help", "Разделы": "Sections",
  "Ваш профиль": "Your profile", "Добавьте имя и фото": "Add a name and photo", "Открыть музыку": "Open Music",
  "Играть": "Play", "Пауза": "Pause", "Дальше": "Next", "Назад": "Previous", "Ещё": "More",
  // Ассистент
  "Спросите Нору… (Enter — отправить, Shift+Enter — новая строка)": "Ask Nora… (Enter to send, Shift+Enter for a new line)",
  "Сообщение": "Message", "Модель ИИ": "AI model", "Отправить": "Send", "Остановить": "Stop",
  "Очистить разговор": "Clear chat", "Нора печатает": "Nora is typing", "Привет": "Hi",
  "Я Нора. Спросите что угодно — отвечу через выбранную модель ИИ.": "I'm Nora. Ask me anything — I'll answer with the AI model you picked.",
  "Составь план дня": "Plan my day", "Объясни простыми словами, что такое DNS": "Explain DNS in simple words",
  "Придумай название для плейлиста": "Suggest a playlist name",
  "Чтобы Нора отвечала, нужен ключ для ": "Nora needs an API key to answer: ", "Добавить ключ": "Add key",
  // Заметки
  "Новая заметка… (Ctrl+Enter — сохранить)": "New note… (Ctrl+Enter to save)", "Новая заметка": "New note",
  "Сохранить": "Save", "Поиск": "Search", "Поиск по заметкам": "Search notes", "заметок: ": "notes: ",
  "Заметок пока нет": "No notes yet", "Ничего не нашлось": "Nothing found", "Щелчок — изменить": "Click to edit",
  "Удалить": "Delete", "Текст заметки": "Note text", "Заметка удалена — Ctrl+Z вернёт её": "Note deleted — Ctrl+Z brings it back",
  "Заметка возвращена": "Note restored",
  // Музыка
  "Вся музыка": "All music", "Плейлисты": "Playlists", "Новый плейлист": "New playlist", "треков: ": "tracks: ",
  "Добавить файлы": "Add files", "Добавить папку": "Add folder", "Поиск по трекам": "Search tracks",
  "Здесь пока пусто": "Nothing here yet",
  "Добавьте файлы или папку кнопками выше — или перетащите их в это окно.": "Add files or a folder with the buttons above — or drop them into this window.",
  "Добавлено треков: ": "Tracks added: ", "В плейлист «": "To playlist “", "Добавлено в «": "Added to “",
  "Новый плейлист с этим треком": "New playlist with this track", "Убрать из библиотеки": "Remove from library",
  "Убрать из плейлиста": "Remove from playlist", "Название плейлиста": "Playlist name", "Переименовать": "Rename",
  "Удалить плейлист": "Delete playlist", "Ничего не играет": "Nothing playing",
  "Двойной щелчок по треку — играть": "Double-click a track to play", "Перемешать": "Shuffle",
  "Повтор: один трек": "Repeat: one track", "Повтор: весь список": "Repeat: whole list", "Повтор выключен": "Repeat off",
  "Позиция": "Position", "Громкость": "Volume", "Не открылся файл: ": "Couldn't open file: ",
  "Отмена": "Cancel", "Готово": "Done",
  // Настройки
  "Выбрать фото…": "Choose photo…", "Убрать фото": "Remove photo", "Имя": "Name", "Как вас зовут": "Your name",
  "Имя пользователя": "Username", "Имя свободно": "Username is available", "Имя пользователя сохранено": "Username saved",
  "Латиница, цифры и «_», от 5 символов": "Latin letters, digits and “_”, 5+ characters",
  "Короткое имя — только 1–2 латинские буквы": "A short name is 1–2 Latin letters only",
  "Минимум 5 символов (или 1–2 буквы)": "At least 5 characters (or 1–2 letters)", "Максимум 32 символа": "32 characters max",
  "Только латиница, цифры и «_»": "Latin letters, digits and “_” only", "Должно начинаться с буквы": "Must start with a letter",
  "Без «_» в конце и двух «_» подряд": "No “_” at the end and no “__”", "Это имя занято": "This name is taken",
  "Не получилось открыть картинку": "Couldn't open the picture",
  "Язык интерфейса. Нора отвечает на том языке, на котором вы ей пишете.": "Interface language. Nora replies in the language you write in.",
  "Модели": "Models", "Добавить модель": "Add model", "Сервис": "Service", "Адрес API": "API URL", "Модель": "Model",
  "Добавить": "Add", "Убрать": "Remove", "Ключи": "Keys", "Ключ ": "Key ", "Где взять ключ": "Get a key",
  "сохранён ": "saved ", "Ключ сохранён": "Key saved", "Модель добавлена и выбрана": "Model added and selected",
  "Укажите модель и адрес (https://…)": "Enter a model and URL (https://…)",
  "Ключи хранятся на этом компьютере в зашифрованном виде и уходят только выбранному сервису.": "Keys are stored encrypted on this computer and are sent only to the chosen service.",
  "Переходы между треками": "Track transitions", "Длина перехода": "Transition length", "с": "s", "выключен": "off",
  "Конец трека плавно затихает, а следующий вступает поверх — как в Spotify. 0 — без перехода.": "The end of a track fades out while the next one fades in — like Spotify. 0 turns it off.",
  "Цвета ровные, без переливов. Текст сам становится светлым или тёмным под цвет.": "Flat colors, no gradients. Text turns light or dark to match.",
  "Фон": "Background", "Меню": "Menu", "Ваши сообщения": "Your messages", "Сообщения Норы": "Nora's messages",
  "Вернуть цвета по умолчанию": "Reset colors",
  "Как устроена Нора": "How Nora works", "Поддержка": "Support",
  "Нашли ошибку или есть идея — напишите в Telegram:": "Found a bug or have an idea? Write to us on Telegram:",
  "Меню слева": "Left menu",
  "Разделы Норы. Сверху — ваш профиль: щелчок открывает эти настройки. Внизу — что сейчас играет.": "Nora's sections. Your profile is on top — click it to open these settings. What's playing is at the bottom.",
  "Разговор с Норой текстом. Модель ИИ выбирается рядом с кнопкой отправки, ключи — во вкладке «ИИ».": "Text chat with Nora. Pick the AI model next to the send button; keys live in the AI tab.",
  "Ваши файлы и плейлисты. Добавляйте файлы, папки или перетаскивайте их в окно. Правый щелчок по треку — в плейлист или убрать, по плейлисту — переименовать или удалить. Клавиши мультимедиа и панель громкости Windows управляют плеером.": "Your files and playlists. Add files or folders, or drop them into the window. Right-click a track to add it to a playlist or remove it; right-click a playlist to rename or delete it. Media keys and the Windows volume flyout control the player.",
  "Короткие записи с поиском. Щелчок по заметке — изменить, Ctrl+Z — вернуть удалённую.": "Short notes with search. Click a note to edit it, Ctrl+Z restores a deleted one.",
  "@username — ваше имя в Норе, как в Telegram: латиница, цифры и «_», от 5 символов или 1–2 буквы. Хранится на этом компьютере: общего сервера у Норы нет.": "@username is your name in Nora, like on Telegram: Latin letters, digits and “_”, 5+ characters or 1–2 letters. It's stored on this computer: Nora has no shared server.",
  "Где хранятся данные": "Where data is stored",
  "В папке %APPDATA%\\Nora Desktop. Ключи ИИ шифруются средствами Windows и не покидают компьютер — кроме запросов к выбранному сервису.": "In %APPDATA%\\Nora Desktop. AI keys are encrypted by Windows and never leave the computer except in requests to the chosen service.",
  // Что нового
  "Версия": "Version", "Заметок к выпускам нет": "No release notes", "Понятно": "Got it",
  "Добро пожаловать в Нору для Windows": "Welcome to Nora for Windows", "Что нового в версии": "What's new in version",
};

export function t(text: string): string {
  return state.lang === "en" ? english[text] ?? text : text;
}
