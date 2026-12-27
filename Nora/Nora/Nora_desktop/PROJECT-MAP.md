# Карта Nora Desktop

Рабочий проект — `Nora_desktop`. Приложение для macOS использует Swift и AppKit. Метрики системы и аудиомост написаны на C, C++ и Objective-C, а виджет использует SwiftUI и WidgetKit.

```mermaid
flowchart TD
    App["Nora · macOS"] --> UI["Интерфейс AppKit<br/>main.swift · экраны · DesignSystem"]
    UI --> Monitor["Monitor.swift<br/>состояние и действия Норы"]
    Monitor --> AI["Диалоги и действия ИИ<br/>AITextStream · AIProviders · NoraAgent"]
    AI --> Providers["Gemini · Claude<br/>OpenAI-совместимые API"]
    AI --> Context["Контекст и манера общения<br/>ConversationContext · NoraCharacter"]
    Monitor --> Voice["Голос<br/>NoraVoice · ModernSpeech · WhisperSpeech"]
    Monitor --> Gestures["Жесты и сборка текста<br/>GestureEngine · GesturePhrase"]
    Monitor --> Features["Музыка · заметки · покупки<br/>дела · календарь · таймеры · сценарии"]
    Monitor --> Mac["Состояние и управление Mac<br/>Core: C · C++ · Objective-C"]
    UI --> Studio["Студия Google<br/>NoraStudio"]
    Studio --> Generation["GeminiStudioProtocol<br/>Nano Banana · Gemini Omni"]
    Studio --> Website["Google AI Studio<br/>WKWebView"]
    UI --> Code["Редактор JSON-сцены<br/>AvatarCode"]
    Code --> Frames["PNG и кадры анимации"]
    Studio --> Avatar["Образы и анимация<br/>PetCustom · PetWindow · PetLife"]
    Frames --> Avatar
    Monitor --> Telegram["Telegram.swift<br/>команды и подтверждения"]
    Telegram --> Direct["Прямое подключение к Telegram Bot API"]
    Telegram --> Gateway["Домашний HTTPS-шлюз<br/>Tools/nora_gateway"]
    Gateway --> Mini["Telegram Mini App<br/>HTML · CSS · JavaScript"]
    Gateway --> Wake["Wake-on-LAN<br/>сетевой пакет пробуждения"]
    App --> Preview["developer-preview.sh<br/>Nora Developer Preview · smoke-тесты"]
    Preview --> Release["release.sh → make-dmg.sh<br/>DMG → подпись → iCloud updater"]
```

## В составе Chat‑5

Эта карта описывает настольное приложение Swift/AppKit. [Общая схема Норы](../docs/ARCHITECTURE.md) описывает Python-сервер, связи с устройствами и интеграции. Разделы окна, чат и их отрисовка находятся в Desktop. Команды Python-сервера начинаются в `../core/nora_main.py`.

## Где искать код

| Задача | Файлы и папки |
|---|---|
| Запуск, восстановление размера окна и меню | `Sources/main.swift`, `WorkspaceLayout.swift`, `WorkspaceChrome.swift` |
| Общие стили и компоненты | `Sources/DesignSystem.swift`, `Theme.swift`, `Controls.swift`, `InstrumentKit.swift`, `ContentComponents.swift`, `Glass.swift` |
| Классический и новый интерфейсы | `Sources/AppearanceScreen.swift` выбирает вид. `InterfaceLayout` в `WorkspaceNavigation.swift` выбирает настройки темы, фона, меню и сообщений. `BackgroundPhoto.swift` хранит отдельные файлы фона. |
| Состояние приложения и выполнение действий | `Sources/Monitor.swift` |
| Чат, микрофон, распознанная фраза и история | `Sources/AssistantScreen.swift`, `AssistantExtras.swift`, `Monitor.swift` |
| Черновики чатов | `Sources/ChatDrafts.swift` хранит текст, пути вложений и выбор модели по ID чата в локальном файле. `AssistantScreen.swift` восстанавливает композер и передаёт выбранную модель в `Monitor.swift`. `Tests/ChatDrafts` проверяет запись, перезапуск и изоляцию. |
| Диктовка черновика | Микрофон поля ввода в `Sources/AssistantScreen.swift` принимает финальный текст из `Monitor.swift`. `ComposerDictation.swift` сохраняет ручной ввод при повторной записи. Esc и смена чата отменяют запись. |
| Экспорт чата, заметок и кадров аватара | `Sources/ExportKit.swift`, `ExportMarkdown.swift`, `AssistantScreen.swift`, `NotesScreen.swift`, `AvatarCodeWindow.swift`, `AvatarCode.swift` |
| Текст музыки | `Sources/Lyrics.swift` показывает Genius или синхронные строки LRCLIB. `TimedLyrics.swift` читает временные метки и отбрасывает запоздавшие ответы при смене трека. |
| Клавиатурные команды | `Sources/WorkspaceNavigation.swift` закрепляет сочетания за ID разделов. Меню «Разделы» в `main.swift` использует их и содержит быстрые действия. «Справка → Горячие клавиши» (⌘/) в `ShortcutSheet.swift` ищет по пунктам меню через `ShortcutCatalog.swift`. |
| Мониторинг ИИ | `Sources/AIUsageScreen.swift` показывает сводку, график по источникам за сегодня, 7 или 30 дней, лимиты и таблицу токенов по моделям. `AIUsage.swift` читает локальную статистику Codex, Claude Code и OpenCode. `Tests/AIUsage` проверяет подсчёт и свёртку истории. |
| Поиск | `Sources/PaletteSearch.swift` ищет приложения и файлы по имени. `SearchResults.swift` показывает категории и результаты. `Sources/main.swift` объединяет их с разделами, командами, настройками, заметками и архивом чатов. `NotesScreen.swift` выделяет текст заметки, а `AssistantScreen.swift` прокручивает чат к найденному сообщению. |
| Именованные ярлыки | `Sources/LaunchShortcuts.swift` хранит ссылки и закладки на файлы. `LaunchShortcutActions.swift` обслуживает правки, поиск и голосовые команды. Ярлыки редактируются в разделе «Команды». |
| Предпросмотр сценариев | `Sources/Scenarios.swift` проверяет шаги и показывает их по порядку. На Mac запуск начинается после подтверждения. `Monitor.swift` открывает тот же предпросмотр из текста и голоса. |
| Журнал действий | `Sources/ActionJournal.swift` описывает записи и закреплённые команды. `Monitor.swift` хранит журнал, распознаёт повтор по имени и исполняет сохранённые команды. `Commands.swift` показывает поиск, историю и закреплённые записи. |
| Память | `Sources/Memory.swift` ведёт личные записи и обрабатывает голосовые команды. `MemoryScreen.swift` показывает разделы и предпросмотр импорта. `MemoryArchive.swift` проверяет JSON, объединяет совпадения и сохраняет исходные данные при восстановлении. `Tests/MemoryArchive` проверяет перенос и защиту данных. |
| Заметка дня | `Sources/NoteLibrary.swift` хранит ключ местной даты независимо от заголовка. `NotesScreen.swift` открывает заметку кнопкой или через меню шаблонов. `Monitor.swift` обрабатывает ту же фразу из «Ассистента». |
| Провайдеры ИИ, поток и ключи | `Sources/AIProviders.swift`, `AITextStream.swift`, `ApiKeys.swift` |
| Озвучка VoiceStudio и письма Resend | «Подключения» в `Sources/Screens.swift` открывают формы из `StudioServicesView.swift`. `StudioServices.swift` обращается к локальному VoiceStudio и к API Resend. Для Resend используется существующее хранилище ключей из `ApiKeys.swift`. |
| Генерация и встроенный сайт Google | `Sources/NoraStudio.swift`, `Sources/GeminiStudioProtocol.swift` |
| Напоминания | `Sources/ReminderSchedule.swift` разбирает срок и вычисляет следующее еженедельное срабатывание. `Monitor.swift` показывает предпросмотр, принимает подтверждение и хранит записи. `AssistantScreen.swift` обрабатывает ввод в чате, а `ListScreens.swift` показывает срок и повтор. |
| Временный режим «Не беспокоить» | `Sources/QuietMode.swift` хранит срок, распознаёт команды и выключает режим. `Monitor.swift` применяет состояние, `Settings.swift` показывает переключатель и сроки, `AssistantExtras.swift` хранит отдельное состояние «Фокуса». |
| Справочник голосовых команд | `Sources/VoiceCommands.swift` содержит команды и проверяемые примеры. `ShortcutSheet.swift` показывает фразы по группам и фильтрует их по вводу. Справочник доступен из `AssistantScreen.swift` и `Settings.swift`. |
| Локальное распознавание речи | `Sources/ModernSpeech.swift`, `WhisperSpeech.swift`, `LegacySpeechCompletion.swift`. Whisper повторяет неуспешную попытку на CPU. |
| Шум и автоостановка речи | `Sources/SpeechInput.swift` обрабатывает звук на входе обоих движков Apple и оценивает фоновый уровень. `Monitor.swift` ждёт паузу и финальный результат. Десять файлов для проверки лежат в `Tests/SpeechInput/Fixtures`. |
| Словарь распознавания | `Sources/SpeechDictionaryEditor.swift` открывается из настроек голоса. `SpeechLexicon.swift` хранит личные подсказки локально и передаёт их в оба движка Apple и Whisper. |
| Голос и характер | `Sources/NoraVoice.swift` выбирает голос. `SpeechRendering.swift` готовит подсказки ударений для Silero и SpeechKit и фразы для системного голоса. `Resources/nora_tts_server.py` синтезирует Silero. Характер и контекст находятся в `NoraCharacter.swift` и `ConversationContext.swift`. |
| Жесты | `Sources/GesturesWindow.swift`, `Sources/GestureEngine.swift`, `Sources/GesturePhrase.swift`, `Resources/Gestures` |
| Аватар из JSON | `Sources/AvatarCode.swift` (парсер и рендер), `AvatarCodeWindow.swift` (окно) |
| Образы и воспроизведение кадров | `Sources/PetCustom.swift`, `Sources/PetWindow.swift`, `Sources/PetLife.swift`, `Sources/VideoAvatar.swift` |
| Живые 3D-питомцы (Мишка, Кот) | `Sources/Pet3D.swift` (прозрачное окно, своя схема загрузки, мост к странице), `Resources/Pet3D` (страница three.js, модели `.glb`, вендорованный three.js). Кадры рисует WebKit в реальном времени; `PetWindow.swift` даёт взгляд, рот, настроение и жесты. |
| Telegram в приложении | `Sources/Telegram.swift`, `Sources/TelegramControl.swift`, `Sources/TelegramPersonal.swift`, `Sources/TelegramMusic.swift` |
| Подключение к домашнему шлюзу | `Sources/TelegramRelay.swift`, `Sources/TelegramMiniState.swift` |
| Шлюз, Mini App и инструкции сервера | `Tools/nora_gateway` |
| Метрики и аудиомост macOS | `Core/sysmon.c`, `Core/metrics.cpp`, `Core/audio_bridge.m` |
| Виджет рабочего стола | `Widget` |
| Группы меню, названия разделов и переходы | `Sources/WorkspaceNavigation.swift`, `Localizer.swift`, `SectionHistory.swift`, `main.swift`. «Расширения» и «Аватар» ведут на разные экраны в новом интерфейсе. |
| Сетка виджетов | `Sources/WorkspaceLayout.swift`, `Screens.swift` |
| Прототип компоновки | `Preview/Nora-UX-Demo/Package.swift`, `index.html`, `Nora Browser Demo.html` |
| Сборка для разработчиков | `developer-preview.sh`, `Sources/DeveloperPreview.swift`, `Preview/Developer/<версия>` |
| Релиз и автообновление | `release.sh`, `build.sh`, `make-dmg.sh`, `publish-update.sh`, `Sources/Updater.swift` |
| Проверки | `Tests/run.sh` запускает Swift- и Python-наборы, AppKit-компоненты и проверку раскладки. `../.github/workflows/desktop.yml` собирает универсальное приложение на macOS и сохраняет отчёт о том же прогоне. |

## Навигация Desktop

- `WorkspaceNavigation.swift` определяет 24 пункта, принадлежность к группам, избранное и сохранённое раскрытие. В новом виде семь основных разделов видны сразу. «Библиотека» и «Нора и Mac» раскрываются на месте. Если группа свёрнута, выбранный экран остаётся виден. Закреплённые пункты находятся сверху.
- `SidebarView` и `NoraWindowController` в `main.swift` связывают панель с экранами, общей строкой поиска и клавиатурными переходами. Сворачивание групп не меняет порядок переходов по сочетаниям клавиш.
- `AssistantScreen.swift` показывает чат, дополняет ленту при новых сообщениях, обновляет текущий ответ на месте и хранит выбор видимости истории отдельно для каждого вида. В новом виде история по умолчанию закрыта. Прежний явно сохранённый выбор переносится при первом открытии нового вида.
- В новом «Ассистенте» экспорт, цвета сообщений, жесты и настройки находятся в меню «Действия чата». История доступна рядом с меню, а основные инструменты ввода остаются у поля сообщения. Пока готовится или звучит голос, озвучку можно остановить кнопкой с динамиком или Esc.
- `OverviewScreen.swift` выводит сводку дня. В новом виде ресурсы, сеть, активность и обслуживание собраны в раскрываемом разделе «Состояние Mac». Сохраняются видимость раздела и настройки отдельных блоков.

## Источники мониторинга ИИ

Codex — счётчики и последние лимиты из `~/.codex/sessions`. Claude Code — токены из `~/.claude/projects`, лимиты из официальной строки состояния после подключения команды из Норы. OpenCode — статистика сообщений из локальной базы SQLite в режиме чтения. Подсчёт охватывает локальные сессии за выбранный период. Экран показывает неполные источники и отметку времени у лимитов. Команда Claude сохраняет два значения лимитов со сроком сброса и временем снимка.

## Границы интеграций

- API-ключ Gemini и вход на сайт Google — разные способы доступа. Сессия внешнего браузера не переносится автоматически в WKWebView.
- VoiceStudio запускается отдельно и слушает `127.0.0.1:3900`. Озвучка из раздела «Подключения» использует голос из локальной студии. Настройка голоса ответов Норы находится в отдельном разделе.
- Отправка через Resend начинается после нажатия «Отправить» в форме письма. Для реального адреса отправителя нужен подтверждённый домен. Черновик остаётся в памяти формы, ключ хранится в Связке ключей macOS.
- Прямое подключение бота и домашний шлюз — альтернативные режимы. Один токен не должен одновременно опрашиваться двумя процессами.
- Для Mini App на телефоне нужны постоянно работающий шлюз и публичный HTTPS-адрес. Шлюз ещё нужно установить на домашний сервер.
- Wake-on-LAN отправляет пакет. Возможность пробуждения зависит от оборудования и сети.
- JSON-аватар описывает формы и кадры. Произвольные Swift/JavaScript-программы в этом редакторе не исполняются.
- Каталог названий РЖЯ помогает обучать свои жесты. Он не заменяет модель полного автоматического перевода жестового языка.

## В планах

- Совместный календарь, заметки и списки покупок. План включает приглашения, права участников и синхронизацию между устройствами. Покупки реализованы в `Tools/nora_gateway/shared_shopping.py` и `Tools/nora_gateway/shopping/`. Для проверки на двух устройствах нужен публичный шлюз.
- Банковская интеграция начинается с чтения баланса и операций после выбора страны и банка.

Критерии готовности и зависимости описаны в [дорожной карте](Roadmap/ROADMAP.md#позже--312-месяцев).

## Проверка раскладки и обновления

В новом интерфейсе `DesignSystem.swift` задаёт минимальный размер кнопок и текстовых действий. `Controls.swift` применяет его к общим кнопкам и системным меню выбора, а `InstrumentKit.swift` — к текстовым действиям и переключателям будильников.

`Sources/LayoutCheck.swift` строит 24 экрана на пробных данных. `NORA_LAYOUT_CHECK=1` запускает проверку, `NORA_LAYOUT_WIDTH` и `NORA_LAYOUT_HEIGHT` задают размеры области содержимого, `NORA_THEME=light|dark` выбирает тему, а `NORA_LAYOUT_PNG` сохраняет снимки. `NORA_LAYOUT_TARGETS=1` отдельно перечисляет найденные интерактивные элементы с рамкой меньше 44 × 44 точек. `Tests/WorkspaceNavigation` проверяет группы меню, пользовательские названия и раздельное хранение оформления. `Tests/WorkspaceLayout` проверяет восстановление кадра окна.


1. Собрать `./developer-preview.sh <версия>` из рабочих исходников. Скрипт запускает самотест собранного приложения, затем запускает полный набор `Tests/run.sh` и создаёт ZIP с отдельным идентификатором приложения.
2. Открыть Developer Preview на Mac. Проверить выбранный раздел после перехода, кнопку «Назад» при полноэкранном окне, сворачиваемую историю чата и виджеты при двух и трёх колонках. Демо запускается в контейнере App Sandbox, хранит собственные настройки и использует пробные данные. В нём недоступны реальные ключи, сетевые подключения, автообновление и системный виджет.
3. Выпустить `./release.sh <версия>` после проверки. Перед сменой версии скрипт сверяет отпечаток исходников и результаты автоматических тестов, поэтому после изменений нужно пересобрать Preview. Штатная сборка выпускает универсальный DMG и публикует подписанное обновление в iCloud.

Для отдельного автоматического прогона запустите `./Tests/run.sh "Nora Desktop.app" build/desktop-checks` после сборки. Набор проверяет по 24 экрана в двух видах, двух темах и четырёх размерах. Ошибка останавливает создание метки `tested.sha256` для релиза.

Графический прогон выполняется отдельно. Метка `tested.sha256` фиксирует автоматическую проверку и совпадение исходников, у неё нет статуса ручной проверки.

Если графический запуск AppKit недоступен, `Preview/Nora-UX-Demo/Nora Browser Demo.html` открывает интерактивный макет на экспортированных снимках одним локальным файлом. В нём доступны переходы по разделам, «Назад», обе темы и три размера виджета. Это отдельная проверка интерфейса. Она не заменяет запуск Developer Preview с реальными классами Nora Desktop.

Исходники демонстрации находятся в `Preview/Nora-UX-Demo`. В нативном окне
`Sources/NoraDemo/DemoMaterials.swift` применяет Liquid Glass к боковой панели, верхней строке
и полю чата на macOS 26 и новее. На более ранних версиях используются системные материалы AppKit.
В браузерной демонстрации оформление стекла воспроизводится на снимках. Нативный прототип выгружает
PNG и координаты кнопок командой `swift run NoraDemo --export screenshots` из этой папки.
Для проверки раскладки при трёх размерах окна запустите `swift run NoraDemo --test`. После экспорта
`python3 build-browser-demo.py` собирает локальный HTML. Для проверки переходов, состояния
«Назад» и переключения размеров и тем запустите `node test-browser-demo.cjs` из той же папки.
