# Security & Entitlements Audit Report (S10)

- **Generated (UTC):** 2026-12-29 10:57:09Z
- **App Version:** `0.9.7` (`ru.nora.desktop`)
- **Minimum macOS:** `12.0`
- **ATS Config:** `{"NSExceptionDomains": {"127.0.0.1": {"NSExceptionAllowsInsecureHTTPLoads": true}}}`

## Privacy Usage Descriptions (`Resources/Info.plist`)

| Key | Description |
|---|---|
| `NSAppleEventsUsageDescription` | Нужно для команд «Выйти», «Перезагрузить» и «Выключить» — они отправляются системным событиям. |
| `NSCalendarsFullAccessUsageDescription` | Показывать события из выбранного календаря Apple и создавать встречи после вашего подтверждения. |
| `NSCalendarsUsageDescription` | Показывать события из выбранного календаря Apple и создавать встречи после вашего подтверждения. |
| `NSCameraUsageDescription` | Нора смотрит на руки, чтобы понимать жесты. Видео не сохраняется и никуда не отправляется. |
| `NSDesktopFolderUsageDescription` | Нора открывает отсюда картинки для аватара, видео для живого аватара и файлы, которые вы прикрепляете к разговору. |
| `NSDocumentsFolderUsageDescription` | Нора открывает отсюда картинки для аватара, видео для живого аватара и файлы, которые вы прикрепляете к разговору. |
| `NSDownloadsFolderUsageDescription` | Нора открывает отсюда картинки для аватара, видео для живого аватара и файлы, которые вы прикрепляете к разговору. |
| `NSLocalNetworkUsageDescription` | Проверять состояние устройств и передавать команды выбранному вами домашнему серверу Норы. |
| `NSMicrophoneUsageDescription` | Нора слушает ваш голос, чтобы понять просьбу и ответить. |
| `NSSpeechRecognitionUsageDescription` | Нора распознаёт сказанное, чтобы обдумать и ответить голосом. |

## Widget Entitlements (`Widget/Widget.entitlements`)

| Entitlement | Value |
|---|---|
| `com.apple.security.app-sandbox` | `True` |
| `com.apple.security.temporary-exception.files.home-relative-path.read-only` | `['/Library/Application Support/Nora/Widget/']` |

## Pinned Dependencies

- **Sparkle:** `2.10.0` (SHA-256: `c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c`)
- **Python `pyproject.toml` version:** `2.1.0`
- **Windows `package.json` dependencies count:** `5`
