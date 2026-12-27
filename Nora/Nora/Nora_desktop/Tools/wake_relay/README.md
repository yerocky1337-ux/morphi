# Удалённое управление Mac через Telegram

Бот работает на постоянно включённом устройстве в той же локальной сети, что и Mac
(Raspberry Pi, мини-ПК, NAS). Через Telegram он будит Mac по Wake-on-LAN и выполняет
остальные команды по SSH. Зависимостей нет: Python 3.10+, стандартная библиотека и
системный `ssh`.

## Что умеет

| Команда | Действие |
|---|---|
| `/menu` | inline-меню со всеми кнопками |
| `/wake` | WoL-пакет, затем ping до ответа или таймаута |
| `/status` | онлайн/офлайн, аптайм, батарея, CPU, свободная RAM |
| `/screenshot` | снимок экрана Mac (JPEG, уменьшен до 1920 px) |
| `/lock` | заблокировать экран |
| `/sleep` | усыпить Mac |
| `/shutdown`, `/restart` | только после кнопки «Подтвердить» |
| `/run <имя>` | команда из белого списка `config.yaml` |
| `/config` | параметры без секретов |
| `/help` | список команд |

Текстовые синонимы: «разбудить», «статус», «скриншот», «сон», «блокировка»,
«выключить», «перезагрузить».

Безопасность: только ваш Telegram user ID в личном чате; токен и ID — в `.env`;
подтверждение деструктивных действий живёт 60 секунд; `/run` не принимает
пользовательские аргументы; лимиты на частоту; все команды пишутся в лог.

## 1. Бот в Telegram

1. @BotFather → `/newbot` → сохраните токен.
2. Скопируйте папку на всегда включённое устройство, создайте `.env`:

```sh
cp .env.example .env
chmod 600 .env
```

3. Впишите `NORA_BOT_TOKEN`. Остальное заполним после настройки Mac.
4. Узнайте свой user ID: заполните только токен и запустите `python3 relay.py --identify`,
   отправьте боту `/start` в личном чате. ID появится в выводе.
5. Вернитесь в `.env`: `NORA_OWNER_ID=<ID>`. Бот игнорирует всех остальных.
6. Нужен отдельный бот: одновременно опрашивать одного бота двумя программами нельзя.

## 2. Настройки

`config.yaml` (скопируйте `config.yaml.example`): MAC, broadcast, адрес Mac, SSH,
таймауты, лимиты, команды питания и белый список `/run`. `config.yaml` не содержит
секретов. Переменные окружения из `.env` важнее значений в `config.yaml` для
подключения и секретов; старые имена `NORA_WAKE_*` поддерживаются.

`.env` можно держать в `/etc/nora-wake-relay.env` (systemd) — тогда `config.yaml`
лежит рядом с `relay.py` в `WorkingDirectory`.

## 3. Mac: Wake-on-LAN

1. Системные настройки → «Энергосбережение» (или «Аккумулятор» → «Параметры»):
   включите «Выход из сна для доступа по сети» / "Wake for network access".
2. Узнайте MAC адаптера: `networksetup -listallhardwareports`.
3. Broadcast — широковещательный адрес подсети. Для `192.168.1.0/24` это обычно
   `192.168.1.255`; проверьте маску: `ipconfig getifaddr en0` и настройки роутера.
4. Ethernet надёжнее Wi-Fi. На Apple Silicon WoL будит Mac из сна; после полного
   выключения — не гарантируется. Некоторые модели требуют питания от сети.

Проверка: при выключенном экране отправьте `/wake`. Пакет уходит в сеть relay,
затем бот ждёт ping до `timeouts.wake` секунд.

## 4. Mac: SSH и разрешения

1. Системные настройки → «Основные» → «Общий доступ» → включите «Удалённый вход».
2. Создайте ключ на relay и скопируйте его на Mac:

```sh
ssh-keygen -t ed25519 -f ~/.ssh/nora_wake -N ''
ssh-copy-id -i ~/.ssh/nora_wake.pub nora@192.168.1.10
ssh -o BatchMode=yes -i ~/.ssh/nora_wake nora@192.168.1.10 uptime
```

3. В `config.yaml` укажите `mac.host`, `mac.ssh_user`, `mac.ssh_key`.
4. Скриншот: «Конфиденциальность и безопасность» → «Запись экрана» → добавьте
   `/usr/sbin/sshd` (или `sshd-keygen-wrapper`) и включите. Без этого macOS вернёт
   пустое изображение. Снимок возможен только при активной графической сессии.
5. Блокировка и сон по умолчанию используют `osascript`/System Events. Разрешите
   sshd «Универсальный доступ» и «Автоматизацию» либо замените команды.
6. Если `osascript` не подходит, используйте sudoers для питания. Пример
   `/etc/sudoers.d/nora-wake-relay`:

```
nora ALL=(root) NOPASSWD: /sbin/shutdown
```

и в `config.yaml`:

```yaml
commands:
  shutdown: sudo -n /sbin/shutdown -h now
  restart: sudo -n /sbin/shutdown -r now
  sleep: sudo -n /usr/bin/pmset sleepnow
```

Не давайте NOPASSWD на произвольные команды — только на конкретные бинарники.
Если используете `sudo` в `commands`, уберите `NoNewPrivileges=true` из systemd-unit:
иначе sudo не сможет повысить права. Ключ SSH держите там, где служба может его
прочитать (`ProtectHome=read-only` разрешает чтение из домашнего каталога).

## 5. Запуск

```sh
python3 relay.py            # проверка вручную
python3 relay.py --identify # узнать user ID
```

Все параметры проверяются при старте: неверный токен, MAC или порт дают понятную
ошибку и код 2.

### systemd

```sh
sudo useradd --system --home /opt/nora-wake-relay --shell /usr/sbin/nologin nora-wake
sudo mkdir -p /opt/nora-wake-relay
sudo cp relay.py settings.py maclink.py config.yaml /opt/nora-wake-relay/
sudo cp .env /etc/nora-wake-relay.env && sudo chmod 600 /etc/nora-wake-relay.env
sudo cp nora-wake-relay.service.example /etc/systemd/system/nora-wake-relay.service
sudo systemctl daemon-reload
sudo systemctl enable --now nora-wake-relay
sudo systemctl status nora-wake-relay
journalctl -u nora-wake-relay -f
```

### launchd (macOS как always-on)

Скопируйте `com.nora.wake-relay.plist.example` в `~/Library/LaunchAgents/`, замените
пути и токен, затем:

```sh
launchctl load ~/Library/LaunchAgents/com.nora.wake-relay.plist
launchctl list | grep nora
```

### Docker

```sh
cp .env.example .env && cp config.yaml.example config.yaml
docker compose up -d --build
docker compose logs -f
```

Нужен `network_mode: host`, иначе broadcast может не дойти до локальной сети;
Docker Desktop на macOS/Windows для этого не подходит. В образе есть `ssh` и
`ping`. Ключ SSH смонтируйте внутрь и укажите путь в `NORA_SSH_KEY`, например:

```yaml
    volumes:
      - ./config.yaml:/app/config.yaml:ro
      - ~/.ssh/nora_wake:/keys/nora_wake:ro
    environment:
      NORA_SSH_KEY: /keys/nora_wake
```

Пользователь контейнера (65534) должен иметь право прочитать ключ.

### OpenWrt

Файлы `openwrt.config.example` и `openwrt.init.example`. Нужны Python 3.10+,
исходящий HTTPS и UDP broadcast; входящие порты открывать не нужно. В
`/etc/config/nora-wake-relay` задайте token, owner, mac, broadcast и host, а также
`user` и `key` для SSH. Ключ должен быть доступен пользователю `nobody`, от которого
запускается relay. После правки: `/etc/init.d/nora-wake-relay restart`, проверка —
`/status` в боте.

### launchd: доступ к файлу

`com.nora.wake-relay.plist.example` содержит токен открытым текстом. Ограничьте
права: `chmod 600 ~/Library/LaunchAgents/com.nora.wake-relay.plist`.

## 6. Что проверить руками

- [ ] «Выход из сна для доступа по сети» включён, MAC и broadcast верные.
- [ ] `ssh -o BatchMode=yes ... uptime` работает без пароля.
- [ ] `/wake` будит Mac; `/status` показывает данные.
- [ ] `/screenshot` присылает изображение, а не ошибку разрешений.
- [ ] `/lock`, `/sleep`, `/shutdown`, `/restart` срабатывают (с подтверждением).
- [ ] `/run` отдаёт только команды из `config.yaml`.
- [ ] `.env` с правами 600, токен не попал в переписку и репозиторий.
- [ ] После перезагрузки relay стартует сам и пишет лог.

## Ошибки и ограничения

- **Mac офлайн** — ping и SSH не ответили. Проверьте питание, сеть и запущен ли Mac.
- **SSH недоступен, ping идёт** — Remote Login, ключ, `BatchMode`, известный хост.
- **WoL не будит** — Wi-Fi, настройка Energy Saver, subnet-directed broadcast,
  полностью выключенный Mac. Пакет уходит, но доставку гарантировать нельзя.
- **Скриншот пустой** — нет разрешения «Запись экрана» у sshd или нет активной сессии.
- **Питание не срабатывает** — TCC/Automation для sshd либо настройте sudoers.
- **Два экземпляра** — Telegram отдаёт обновления только одному поллеру; старый
  процесс нужно остановить, иначе часть команд «теряется».
- Токен утёк — перевыпустите в @BotFather и обновите `.env`.

## Тесты

```sh
python3 -m unittest discover -s . -p 'test_*.py' -v
```

Тесты не ходят в сеть: SSH, ping, скриншот и Telegram подменяются.
