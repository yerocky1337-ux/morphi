# Задачи для Astra 6.3 и Xcode

Проект `NoraDesktop.xcodeproj` открывается в Xcode. Схема — **Nora Desktop**, она собирает приложение, виджет и вкладывает Sparkle.

Сборка из терминала:

```bash
xcodebuild -project "NoraDesktop.xcodeproj" -scheme "Nora Desktop" -configuration Debug -derivedDataPath build-xcode CODE_SIGN_IDENTITY=- build
```

Готовое приложение: `build-xcode/Build/Products/Debug/Nora Desktop.app`.
Старая сборка без Xcode остаётся рабочей: `./build.sh` и `./build.sh --native`.
Полный набор проверок: `./Tests/run.sh "Nora Desktop.app" build/desktop-checks` и `./check-strict-concurrency.sh`.

Документы в этой папке (`docs/Astra/`):

1. `промпт-аудит-и-дизайн.md` — исправить баги и довести интерфейс.
2. `промпт-анимация-лирики.md` — сделать текст песни с прокруткой, центрированием активной строки, edge-fade и плавной анимацией, как в Dynamic Island (Vorssaint).
3. `идеи-и-аналоги.md` — список идей и аналогов для Норы.

Код приложения не менялся: добавлен только Xcode-проект и эти документы.
