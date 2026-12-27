# Разбор `web_nora/` — фронтенд с авторизацией Supabase

**Файлы:** index.html 51 стр, login.html 111, register.html 162, confirm.html 66, forgot-password.html 50, auth.js 520, index.js 350, supabaseClient.js 68, supabase.js 42, style.css 952.
Все файлы в валидном UTF-8, синтаксис JS проверен (`node --check`) — ошибок нет.

---

## 0. Сначала — опровержение моей прошлой гипотезы

В первом отчёте я предположил, что `web_nora/js/js/` — это битые пути и скрипты не загружаются. **Это неверно.** Все пять HTML-страниц ссылаются именно туда, где файлы лежат:

```html
<script src="js/js/supabaseClient.js"></script>
<script src="js/js/auth.js"></script>
```

Пути совпадают, всё загружается. Вложенность `js/js/` — косметический дефект (см. §6), а не баг.

Также **не подтвердилось** подозрение про дубли `supabase.js` / `supabaseClient.js`: это не копии. `supabaseClient.js` — единственная точка создания клиента, `supabase.js` — compat-шим для старых страниц.

## 0.1 Что уже починено (видно по комментариям в коде)

| Было | Стало |
|---|---|
| `VB_Auth` не объявлен → `ReferenceError` на каждой загрузке index.html | объект `VB_Auth` создан и повешен на `window` (auth.js:124–219) |
| `setTimeout` 1500 мс + «Вход выполнен! (Демо-режим)» | настоящие `signInWithPassword` / `signUp` / `verifyOtp` / `resetPasswordForEmail` |
| Второй `createClient()` с заглушками `'ВАШ-ANON-КЛЮЧ'` | один клиент в `supabaseClient.js`, остальные его переиспользуют |
| ID в JS не совпадали с разметкой (`vb-reg-password`, `vb-reg-terms`, `vb-register-submit`, `vb-reg-alert`) | сведены с реальными (`vb-reg-pass`, `vb-reg-agree`, `vb-register-btn`, `vb-register-alert`) |
| Голый `await` → при сетевом сбое спиннер залипал навсегда | обёртка `call()` с `Promise.race` и таймаутом 15 с, `finally { setLoading(btn,false) }` |
| Класс `loading` (в CSS его нет) | `LOADING = 'vb-lgn-loading'` — совпадает со style.css |
| Гейт `if (termsCheckbox && registerBtn)` всегда ложен → регистрация без согласия | `sync()` вызывается сразу и на `change`, кнопка реально блокируется |

Проверил автоматически: **все ID, которые ищет JS, присутствуют в HTML** (единственное исключение — `nora-toast`, он создаётся динамически). Расхождений нет.

---

## 1. 🔴 КРИТИЧНО: `promptSimple` падает с `Illegal invocation`

**index.js:46–50** (исходная версия):
```js
const promptSimple = (label, def = '') => {
    const w = window;
    const v = (w.prompt || prompt)(label, def);   // ← баг
    return v === null ? null : String(v);
};
```

`(w.prompt || prompt)(...)` вызывает функцию **без получателя**. Файл обёрнут в `'use strict'`, значит `this === undefined`. Методы `Window` по WebIDL (`[Global]`) требуют, чтобы `this` был объектом Window, иначе браузер бросает TypeError:

- Chrome: `TypeError: Failed to execute 'prompt' on 'Window': Illegal invocation`
- Firefox: `TypeError: 'prompt' called on an object that does not implement interface Window`

**Что ломается:** все 7 действий виджетов, которым нужен ввод — `connect_music`, `add_note`, `add_shop`, `add_reminder`, `add_event`, `set_mood` (+ мёртвый `addNoteInline`). То есть после успешного входа главная страница отрисовывает 8 виджетов, но **ни одна кнопка «+ Добавить» не работает**, а в консоли ошибка.

**Фикс** (внесён в патч):
```js
const promptSimple = (label, def = '') => {
    if (typeof window.prompt !== 'function') return null;
    const v = window.prompt(label, def);          // вызов как метод window
    return v === null ? null : String(v);
};
```

Проверьте в DevTools → Console на текущей версии: `(() => { 'use strict'; const p = window.prompt; p('тест'); })()` — должно упасть с Illegal invocation.

---

## 2. 🔴 КРИТИЧНО: `confirm.html` недостижим — страницу ввода кода не увидеть

**auth.js:391** внутри `initConfirm()`:
```js
VB_Auth.requireAuth().then((user) => { if (user) location.href = 'index.html'; });
```

**auth.js:126–135**, `requireAuth`:
```js
if (error || !data?.session) { location.href = 'login.html'; return null; }
```

Цепочка после регистрации:
1. `register.html` → `signUp()` → Supabase требует подтверждения почты → **сессии ещё нет** (`res.needsConfirm = !res.data?.session` = true)
2. `location.href = 'confirm.html?email=...'` (auth.js:322)
3. `confirm.html` → `initConfirm()` → `requireAuth()` → `getSession()` → сессии нет → **`location.href = 'login.html'`**

Пользователя мгновенно выбрасывает на login.html, форму с шестью ячейками кода он не видит никогда. OTP-ветка регистрации мертва.

Обратный случай тоже не спасает: если в Supabase выключено «Confirm email», `signUp` сразу вернёт сессию → `needsConfirm = false` → уход на `index.html`, и `confirm.html` опять не открывается. **Страница недостижима в обоих конфигурациях.**

**Фикс:** у `requireAuth` появился параметр `redirect` (по умолчанию `true`, поведение главной не меняется):
```js
async requireAuth(redirect = true) { ... if (redirect) location.href = 'login.html'; ... }
```
и в `initConfirm()` вызов стал `VB_Auth.requireAuth(false)`. Сессия есть (пришли по ссылке из письма) → на главную; сессии нет → остаёмся и вводим код руками.

---

## 3. 🔴 КРИТИЧНО: `verifyOtp` с неправильным `type`

**auth.js:204–206** (исходная):
```js
await call(() => sb.auth.verifyOtp({ email, token, type: 'email' })),
```

`type: 'email'` — это generic Email OTP, который используется вместе с `signInWithOtp()`. Для шестизначного кода, отправленного после `signUp()`, нужен **`type: 'signup'`**. С `'email'` Supabase ответит ошибкой вида «Invalid token» / «Token has expired or is invalid» → `humanize()` покажет «Код устарел, запросите новый», и пользователь зациклится на повторной отправке.

Показательная несогласованность: `resend()` прямо над этим вызывается **правильно** — `sb.auth.resend({ type: 'signup', email })` (auth.js:214).

**Фикс:** `type: 'signup'`.

---

## 4. 🔴 КРИТИЧНО: восстановление пароля не работает до конца

`resetPasswordForEmail(email, { redirectTo: pageUrl('login.html') })` (auth.js:194) письмо отправляет корректно. Дальше цепочка рвётся:

1. Пользователь кликает ссылку → Supabase кладёт токены в URL и создаёт сессию (`detectSessionInUrl: true`)
2. Открывается `login.html` → `initLogin()` → **`VB_Auth.redirectIfAuthed()`** → сессия есть → уход на `index.html`
3. Итог: пользователь залогинен, **но пароль остался старым**

Подтверждающие факты из кода:
- `supabase.auth.updateUser()` **не вызывается нигде** во всём фронтенде (grep по всем `.js` — 0 вхождений)
- в `VB_Auth` нет метода смены пароля
- в `login.html:53–63` есть готовый скрытый блок `#vb-recover-pass-group` с полем «Новый пароль» — его **никто никогда не показывает** (grep: `display:none` задаётся в разметке и больше не трогается)

**Фикс** (внесён в патч):
- `VB_Auth.isRecoveryLink()` — проверяет `type=recovery` в `location.hash` / `location.search`
- `VB_Auth.updatePassword(pass)` → `sb.auth.updateUser({ password })`
- `initLogin()` в режиме восстановления: показывает `#vb-recover-pass-group`, прячет поля email/пароль и строку «Запомнить», меняет подпись кнопки на «Сохранить пароль», **не вызывает `redirectIfAuthed()`**, а на submit сохраняет новый пароль и уходит на главную

Дополнительно проверьте в Supabase → Authentication → URL Configuration, что `.../login.html` для вашего домена добавлен в **Redirect URLs**. Иначе письмо уйдёт на Site URL по умолчанию и `redirectTo` проигнорируется.

---

## 5. 🟠 Авторизация есть, а данных на сервере нет

Ни одного обращения к таблицам: grep по `.from(` / `.insert(` / `.upsert(` / `.rpc(` во всех `.js` — **0 вхождений**. Supabase используется исключительно как auth-провайдер.

Все 8 сущностей главной живут в `localStorage` (index.js:4–13):

| Ключ | Содержимое |
|---|---|
| `nora_sub` | `{tier: 'free'\|'pro', status, expires}` |
| `nora_music` | `{connected, provider, volume, playing, current}` |
| `nora_notes` | массив заметок |
| `nora_shop` | список покупок |
| `nora_reminders` | напоминания |
| `nora_calendar` | события |
| `nora_mood` | `{history[], current}` |
| `nora_streak` | `{count, last}` |

Последствия:
- данные теряются при очистке браузера и не переносятся между устройствами;
- они **не привязаны к аккаунту**, под которым пользователь только что вошёл, — сессия существует отдельно от контента;
- ⚠️ `nora_sub.tier` правится одной строкой в консоли: `localStorage.setItem('nora_sub','{"tier":"pro"}')`. Если на тарифе завязаны платные функции — это дыра. Тариф должен жить в таблице с RLS, а не в браузере.

Ещё нюанс в `storage.get` (index.js:23–26): `JSON.parse(localStorage.getItem(k)) || def` — сохранённые `0`, `false`, `""`, `null` молча заменяются дефолтом. Для объектов и массивов не критично, но если где-то появится скаляр — значение будет теряться. Корректнее:
```js
const raw = localStorage.getItem(k);
return raw === null ? def : JSON.parse(raw);
```

---

## 6. 🟠 `nora-toast` не стилизован и не исчезает

**index.js:32–44** создаёт `<div id="nora-toast" class="nora-toast">`, вешает `.show`, через 2500 мс снимает `.show`.

В `style.css` (952 строки) **слова «toast» нет вообще** — проверил grep'ом. Значит:
- блок отображается как обычный `div` в конце `<body>` — без фона, позиции, отступов;
- снятие класса `.show` ничего не скрывает (скрывать нечем), поэтому **текст уведомления остаётся на экране навсегда** и накапливается при каждом действии.

Патч добавляет в конец `style.css` блок `#nora-toast, .nora-toast` + `.show` в вашей же гамме (`#0f0c29` / `#8e2de2`, Montserrat, fixed bottom-center, blur, `visibility: hidden` по умолчанию) и учитывает `prefers-reduced-motion`.

---

## 7. 🟠 `supabase.js` — мёртвый файл

Не подключён **ни на одной странице**. Единственные упоминания — в комментариях `login.html:106` и `register.html:91` («Раньше здесь подключался supabase.js…»).

Глобальные функции, которые он объявляет (`window.requireAuth`, `window.redirectIfAuthed`, supabase.js:31–41), никто не вызывает: весь код ходит через `VB_Auth.*`.

→ Либо удалить, либо подключить на страницах, если на эти глобалы рассчитывает что-то внешнее (например, старый код в `mini_Nora/static/app.js` — его я не видел, пришлите, проверю).

---

## 8. 🟡 Мёртвый UI и неиспользуемые заготовки

**login.html:**
| Элемент | Статус |
|---|---|
| `#vb-recover-pass-group`, `#vb-recover-password` | скрыты навсегда → оживлены патчем (§4) |
| `#vb-remember` «Запомнить меня» | не читается нигде; `persistSession: true` задан жёстко, чекбокс ни на что не влияет |
| кнопки Google / Yandex | без обработчиков, в разметке честно помечены «пока декоративные» |
| 6 × `.vb-input-error` | JS пишет ошибки в `*-alert`, в эти блоки — никогда |

**style.css — 9 классов-сирот** (определены, но не используются ни в HTML, ни в JS):
`vb-conf-filled`, `vb-conf-wrong`, `vb-lgn-shake`, `vb-reg-success`, `vb-widget--error`, `vb-widget__btn--primary`, `vb-quick-form`, `vb-quick-reply`, `vb-chat-card`

Из них самое обидное — `vb-conf-filled` и `vb-conf-wrong`: стили для состояний ячеек кода **уже написаны**, но `initConfirm()` их не проставляет, поэтому ввод 6-значного кода идёт без визуальной обратной связи. Достаточно в обработчике `input` добавлять `cell.classList.toggle('vb-conf-filled', !!cell.value)`, а при ошибке `verifyOtp` — `vb-conf-wrong` на контейнер.

**index.js — мёртвый код:**
- `addNoteInline` (181–189) — побайтовый дубль `addNote` (164–172), в `map` действий не зарегистрирован, не вызывается ни разу
- `initListener` (316–318) — создаёт скрытую `<form>`, вешает на `document.body` и больше не использует → удалено патчем
- `updateStreak` (132–134) — ветки `else if (s.last === null)` и `else` идентичны (`s.count = 1`), первая избыточна
- `dot.style.background = '#4ade80'` (299) дублирует то, что уже делает CSS-класс `.vb-listening__dot.on` (style.css:902)

**register.html:96–159** — индикатор надёжности пароля написан инлайном в HTML. `strengthText` (строка 100) объявлена и не используется. Логику стоит перенести в `auth.js`, а переменную убрать.

**initListener** (index.js:287–319) — «Нора слушает» это заглушка: `setTimeout` на 8 с, рядом `TODO: подключить Web Speech API`. Кнопка гаснет сама по себе, распознавания нет.

---

## 9. 🔒 Безопасность

**Ключи в `supabaseClient.js:16–17`:**
```js
const SUPABASE_URL = 'https://xtryizvnxgshcwpsfttb.supabase.co';
const SUPABASE_ANON_KEY = 'sb_publishable_SYu3Q9bo8h3to5GTUmYcKA_wH7g4POd';
```

Это **publishable (anon) ключ** — он и рассчитан на публикацию во фронтенде, сам по себе не секрет. Комментарий в файле правильный: service-ключа в коде нет, и это хорошо.

Но anon-ключ безопасен **только при включённом Row Level Security на всех таблицах**. Проверьте: Supabase Dashboard → Authentication → Policies (или Database → Tables → RLS). Если RLS выключен, любой посетитель, открыв исходник страницы, получит полный доступ к данным на запись и чтение. Сейчас таблиц, похоже, нет вовсе (§5), но как только появятся — RLS обязателен.

Дополнительно:
- Ключ стоит вынести из исходника в конфиг сборки/переменные окружения. Проект не под git (§D первого отчёта) — при первом же `git push` ключ уйдёт в историю навсегда.
- `redirectTo: pageUrl('login.html')` должен быть в whitelist Redirect URLs.
- Сайт, открытый по `file://`, не сможет обработать ссылки из писем — `auth.js:116–122` (`isFileProtocol`) это корректно детектирует и предупреждает только в `resetPassword`. Для `signUp` такой проверки нет: при запуске по `file://` регистрация пройдёт, а письмо подтверждения не сработает. Стоит добавить ту же проверку в `register()`.
- Пароль: минимум 6 символов на клиенте (auth.js:308). Совпадает с дефолтом Supabase, но индикатор надёжности в register.html поощряет 8/12/16 — рассогласование планки.

---

## 10. Косметика

- `js/js/` — разровнять в `js/` и поправить 12 ссылок в 5 HTML (по 2–3 на страницу). Делать отдельным коммитом, не смешивая с фиксами.
- `css/style.css` подключается как `css/style.css` — здесь путь правильный, одинарная вложенность.
- В `auth.js:223–228` `showError()` добавляет класс `vb-lgn-error` элементу, у которого уже есть `vb-conf-alert` (login.html:30, register.html:28, confirm.html:31, forgot-password.html:26). Оба класса определены в CSS — проверьте, что они не конфликтуют (например, по цвету фона).
- `showError()` используется и для **успешных** сообщений: `showError(alertEl, 'Код отправлен повторно')` (auth.js:365), `showError(alertEl, res.message)` (auth.js:514). Текст появится в блоке, стилизованном как ошибка. Стоит завести `showSuccess()` с отдельным классом — в CSS как раз лежит неиспользуемый `vb-reg-success` (§8).

---

## 11. Итоговая таблица

| # | Проблема | Файл:строка | Severity | В патче |
|---|---|---|---|---|
| 1 | `window.prompt` вызван без получателя → Illegal invocation, 7 кнопок мертвы | index.js:46–50 | 🔴 | ✅ |
| 2 | `confirm.html` сразу редиректит на login → ввод кода невозможен | auth.js:126–135, 391 | 🔴 | ✅ |
| 3 | `verifyOtp type:'email'` вместо `'signup'` | auth.js:205 | 🔴 | ✅ |
| 4 | Восстановление пароля: нет `updateUser`, скрытое поле не показывается | auth.js:334–376, login.html:53 | 🔴 | ✅ |
| 5 | Данные только в localStorage, тариф правится из консоли | index.js:4–30 | 🟠 | ⛔ требует БД |
| 6 | `nora-toast` без CSS → текст остаётся навсегда | index.js:32–44, style.css | 🟠 | ✅ |
| 7 | `supabase.js` не подключён, глобалы не используются | supabase.js | 🟠 | ⛔ на ваше решение |
| 8 | Мёртвый UI: remember, соц-кнопки, `.vb-input-error` | login.html | 🟡 | ⛔ |
| 9 | 9 классов-сирот в CSS, в т.ч. состояния ячеек кода | style.css | 🟡 | ⛔ |
| 10 | Мёртвый код: `addNoteInline`, скрытая `<form>`, лишняя ветка | index.js:181, 316, 133 | 🟡 | частично |
| 11 | RLS не проверен, ключ в исходнике | supabaseClient.js:16 | 🔒 | ⛔ проверить в дашборде |

---

## 12. Как применить патч

Файлы лежат в `nora_audit/web_nora_fixed/`:
- `auth.js`, `index.js`, `style.css` — исправленные полные версии
- `web_nora.patch` — единый unified diff (проверен: `git apply --check` проходит чисто)

**Вариант А — патчем** (из `Chat-4/Nora/Nora/`, где лежит `web_nora/`):
```bash
cd "/Users/designmanager/Documents/MultiTool/HomeChats/Chat-4/Nora/Nora"
# сначала бэкап
cp -r web_nora ~/Desktop/web_nora_backup_$(date +%Y%m%d_%H%M)
# посмотреть, что изменится
patch -p1 --dry-run < ~/Downloads/web_nora.patch
# применить
patch -p1 < ~/Downloads/web_nora.patch
```

**Вариант Б — просто заменить файлы:**
```bash
cd "/Users/designmanager/Documents/MultiTool/HomeChats/Chat-4/Nora/Nora/web_nora"
cp ~/Downloads/auth.js   js/js/auth.js
cp ~/Downloads/index.js  js/js/index.js
cp ~/Downloads/style.css css/style.css
```

**Проверка после правки** (локальный сервер обязателен — по `file://` Supabase-ссылки не работают):
```bash
cd "/Users/designmanager/Documents/MultiTool/HomeChats/Chat-4/Nora/Nora/web_nora"
python3 -m http.server 8080
# открыть http://localhost:8080/login.html
```

Чек-лист:
1. DevTools → Console — пусто, нет `VB_Auth is not defined` и `Illegal invocation`
2. Регистрация → попадаете на `confirm.html` и **видите 6 ячеек** (раньше выбрасывало на login)
3. Код из письма принимается (раньше «Код устарел»)
4. На главной кнопка «+ Добавить» у заметок открывает диалог ввода
5. Уведомление «Заметка сохранена» появляется внизу по центру и **исчезает через 2,5 с**
6. «Забыли пароль?» → письмо → открывается login.html с полем «Новый пароль» и кнопкой «Сохранить пароль»
7. В Supabase → Authentication → Users у тестового юзера меняется `confirmed_at` и пароль

В `web_nora/` есть ещё `tests/test_web_auth.js` (20K) — я его не видел. Пришлите, проверю, не разъезжаются ли тесты с новыми сигнатурами (`requireAuth(redirect)`).
