/* ═══════════════════════════════════════════════════════════════
   Mini Nora — клиентская логика

   Без внешних библиотек: страница должна открываться даже без
   интернета, а на сцене конференции нельзя ждать загрузку CDN.

   Разделы:
   1. Утилиты        5. Палитра команд
   2. Состояние      6. Панель данных
   3. Чат            7. Поток событий
   4. Шапка          8. Голос и озвучка
   ═══════════════════════════════════════════════════════════════ */

// ─── 1. Утилиты ─────────────────────────────────────────────

const $ = (id) => document.getElementById(id);

/* Текст приходит от пользователя и из памяти, поэтому любой текст,
   попадающий в разметку, экранируется. Иначе фраза «<img onerror=…>»
   из диалога выполнилась бы как код. */
function esc(value) {
  return String(value ?? "").replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[c]);
}

/* Токен доступа: пришёл в адресе при входе с телефона — сохраняем
   и сразу убираем из строки, чтобы он не остался в истории браузера. */
const urlToken = new URLSearchParams(location.search).get("token");
if (urlToken) {
  sessionStorage.setItem("noraToken", urlToken);
  history.replaceState(null, "", location.pathname);
}

function authHeaders() {
  const token = sessionStorage.getItem("noraToken");
  return token ? { "X-Nora-Token": token } : {};
}

async function api(path, options = {}) {
  const response = await fetch(path, {
    ...options,
    headers: {
      "Content-Type": "application/json",
      ...authHeaders(),
      ...(options.headers || {}),
    },
  });

  /* 401 — сервер перезапустили с другим токеном. Просим пароль,
     а не молча показываем пустой интерфейс. */
  if (response.status === 401) {
    const again = prompt("Сервер требует токен доступа. Введите его:");
    if (again) {
      sessionStorage.setItem("noraToken", again.trim());
      return api(path, options);
    }
    throw new Error("Нет доступа");
  }

  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || "Ошибка сервера");
  return data;
}

const nowTime = () => new Date().toLocaleTimeString("ru-RU");

function toast(icon, title, sub = "", kind = "") {
  const node = document.createElement("div");
  node.className = `toast ${kind}`;
  node.innerHTML = `
    <span class="t-ico">${esc(icon)}</span>
    <div><b>${esc(title)}</b>${sub ? `<small>${esc(sub)}</small>` : ""}</div>`;
  $("toasts").append(node);
  setTimeout(() => {
    node.classList.add("out");
    node.addEventListener("animationend", () => node.remove(), { once: true });
  }, 4600);
}

/* Плавно подкручивает число: глаз замечает изменение иначе, чем
   тихо сменившуюся цифру. */
function setCount(id, value) {
  const node = $(id);
  if (!node) return;
  const next = Number(value) || 0;
  if (node.textContent === String(next)) return;
  node.textContent = next;
  node.closest(".stat")?.classList.add("bump");
  setTimeout(() => node.closest(".stat")?.classList.remove("bump"), 520);
}

// ─── 2. Состояние ───────────────────────────────────────────

/* Обращения к localStorage обёрнуты: в приватном режиме Safari и при
   заблокированном хранилище setItem бросает исключение. Раньше
   вызов шёл на верхнем уровне файла, до всех addEventListener, и
   весь app.js падал — страница оставалась без часов и без отправки.
   Второй риск — постороннее значение в хранилище: "noraTheme": "blue"
   давало data-theme="blue", для которого нет блока в CSS, и все
   переменные оказывались неопределёнными (интерфейс «разваливался»). */
const THEMES = ["auto", "light", "dark"];

function load(key, fallback) {
  try {
    return localStorage.getItem(key) ?? fallback;
  } catch {
    return fallback;
  }
}

function save(key, value) {
  try {
    localStorage.setItem(key, value);
  } catch {
    /* хранилище недоступно — работаем без запоминания настроек */
  }
}

const savedTheme = load("noraTheme", "auto");

const state = {
  theme: THEMES.includes(savedTheme) ? savedTheme : "auto",
  tts: load("noraTts", "0") === "1",
  skills: [],
  lastEventId: 0,
  sending: false,
};

// ─── 3. Чат ─────────────────────────────────────────────────

function addMessage(who, text, badge = "") {
  const chat = $("chat");
  const node = document.createElement("div");
  node.className = `msg ${who}`;

  const badgeHtml = badge
    ? `<span class="badge">${esc(badge)}</span>` : "";
  const timeHtml = `<span class="msg-time">${nowTime()}</span>`;

  node.innerHTML = `
    <div class="avatar">${who === "user" ? "🧑" : "⚡"}</div>
    <div class="bubble">${esc(text)}${badgeHtml}</div>
    ${timeHtml}`;

  /* Приветствие лежит в разметке, а история подгружается позже.
     Обычный append оставлял «Привет! Я мини-Нора» сверху, а всю
     переписку — под ним, то есть хронология была перевёрнута.
     Вставляем после первого ребёнка. */
  const greeting = chat.firstElementChild;
  if (greeting) greeting.after(node);
  else chat.append(node);
  /* Прокрутка только если пользователь уже внизу: иначе он читает
     историю, а ответ уводит его вниз и обрывает чтение. */
  const nearBottom =
    chat.scrollHeight - chat.scrollTop - chat.clientHeight < 140;
  if (nearBottom) chat.scrollTop = chat.scrollHeight;
  return node;
}

function showTyping() {
  const node = document.createElement("div");
  node.className = "msg bot";
  node.id = "typing";
  node.innerHTML = `
    <div class="avatar">⚡</div>
    <div class="bubble"><span class="typing"><i></i><i></i><i></i></span></div>`;
  $("chat").append(node);
  $("chat").scrollTop = $("chat").scrollHeight;
  return node;
}

async function send(text) {
  text = (text || "").trim();
  if (!text || state.sending) return;

  state.sending = true;
  $("send").disabled = true;
  $("input").value = "";
  addMessage("user", text);

  const typing = showTyping();
  try {
    const data = await api("/api/chat", {
      method: "POST",
      body: JSON.stringify({ text }),
    });
    typing.remove();
    addMessage("bot", data.reply,
               `${data.intent_label} · ${data.elapsed_ms} мс`);
    if (state.tts) speak(data.reply);
    updateAchievements(data.achievements);
    refreshStatus();
  } catch (error) {
    typing.remove();
    addMessage("bot", `Не получилось: ${error.message}`);
    /* Текст не возвращался в поле: пользователь набрал длинный
       запрос, отправка упала — и сообщение пришлось набирать заново. */
    $("input").value = text;
    $("input").focus();
  } finally {
    state.sending = false;
    $("send").disabled = false;
    $("input").focus();
  }
}

$("form").addEventListener("submit", (event) => {
  event.preventDefault();
  send($("input").value);
});

document.querySelectorAll("[data-send]").forEach((button) => {
  button.addEventListener("click", () => send(button.dataset.send));
});

/* Возврат фокуса в поле: без этого после отправки пришлось бы
   кликать по пустому месту, чтобы продолжить диалог. */
document.addEventListener("click", (event) => {
  if (event.target.closest("#chat") && window.innerWidth > 620) {
    $("input").focus();
  }
});

// ─── 4. Шапка ───────────────────────────────────────────────

function applyTheme(theme) {
  state.theme = theme;
  document.documentElement.dataset.theme = theme;
  save("noraTheme", theme);
  $("btnTheme").title = {
    auto: "Тема: как в системе", light: "Тема: светлая",
    dark: "Тема: тёмная",
  }[theme];
}

applyTheme(state.theme);

$("btnTheme").addEventListener("click", () => {
  const order = ["auto", "light", "dark"];
  applyTheme(order[(order.indexOf(state.theme) + 1) % order.length]);
});

function tickClock() {
  $("clock").textContent = new Date().toLocaleTimeString("ru-RU", {
    hour: "2-digit", minute: "2-digit",
  });
}
tickClock();
/* 15 секунд — слишком редко: после смены минуты на экране до
   15 секунд висит устаревшее время. Тик раз в секунду, и интервал
   гасится при уходе со страницы, чтобы не накапливался. */
const clockTimer = setInterval(tickClock, 1000);
window.addEventListener("pagehide", () => clearInterval(clockTimer));

async function refreshStatus() {
  try {
    const data = await api("/api/status");
    $("greeting").textContent = data.name
      ? `${data.greeting}, ${data.name}` : data.greeting;
    $("dateLine").textContent =
      `${data.weekday}, ${data.date} · ${data.time}`;
    setCount("sFacts", data.stats.facts);
    setCount("sRem", data.stats.reminders);
    setCount("sNotes", data.stats.notes);
    setCount("sShop", data.stats.shopping);
  } catch {
    /* Статус — украшение: если сервер занят, часы всё равно идут. */
  }
}

/* Меню профилей. Список приходит из ядра вместе с текущим, поэтому
   подписи не расходятся с реальными правами доступа. */
const PROFILE_ICONS = {
  owner: "👑", family: "⭐", friend: "👤", guest: "🚪", child: "🧒",
};

function renderTiers(tiers, current) {
  if (!tiers?.length) return;
  $("profileMenu").innerHTML = tiers.map((tier) => `
    <button role="menuitem" data-profile="${esc(tier.profile)}"
            ${tier.profile === current ? 'aria-current="true"' : ""}>
      <span>${PROFILE_ICONS[tier.profile] || "•"} ${esc(tier.label)}
        <em class="tier-name">${esc(tier.level)}</em></span>
      <small>${esc(tier.can)}</small>
    </button>`).join("");
}

async function loadProfile() {
  const data = await api("/api/profile").catch(() => null);
  if (!data) return;
  $("profileIcon").textContent = data.icon;
  $("profileName").textContent = data.level;
  renderTiers(data.tiers, data.profile);
  if (data.name) {
    $("input").placeholder = `Напишите Норе, ${data.name}…`;
  }
}

/* Показать или скрыть меню доступа. force=true открывает,
   force=false закрывает, без аргумента — переключает. */
function toggleProfileMenu(force) {
  const menu = $("profileMenu");
  if (!menu) return;
  menu.hidden = force === undefined ? !menu.hidden : !force;
  $("profileBadge").setAttribute("aria-expanded", String(!menu.hidden));
}

$("profileBadge").addEventListener("click", (event) => {
  event.stopPropagation();
  toggleProfileMenu();
});

document.addEventListener("click", () => toggleProfileMenu(false));

$("profileMenu").addEventListener("click", async (event) => {
  const button = event.target.closest("[data-profile]");
  if (!button) return;
  const data = await api("/api/profile", {
    method: "POST",
    body: JSON.stringify({ name: button.dataset.profile }),
  }).catch((e) => ({ error: e.message }));

  if (data.error) return toast("⚠️", "Не получилось", data.error);

  $("profileMenu").hidden = true;
  renderTiers(data.tiers, data.profile);
  toast(data.icon, `Профиль: ${data.level}`, "Права доступа обновлены");
});

/* ─── Палитра команд ───────────────────────────────────────── */

let paletteIndex = 0;

async function loadSkills() {
  if (state.skills.length) return state.skills;
  const data = await api("/api/skills");
  state.skills = data.skills;
  return state.skills;
}

function renderPalette(filter = "") {
  const list = $("paletteList");
  const query = filter.trim().toLowerCase();
  /* Без ?. здесь одно лишнее поле в ответе /api/skills роняло
     обработчик ввода целиком, и палитра переставала работать
     без всякого сообщения об ошибке. */
  const found = state.skills.filter((skill) =>
    !query ||
    (skill.label || "").toLowerCase().includes(query) ||
    (skill.example || "").toLowerCase().includes(query));

  if (!found.length) {
    list.innerHTML = `<p class="empty"><span class="big">🔍</span>
      Ничего не нашлось. Попробуйте «погода» или «напомни».</p>`;
    return;
  }

  list.innerHTML = found.map((skill, i) => `
    <button class="pal-item" data-example="${esc(skill.example)}"
            data-send-text="${esc(skill.example)}"
            aria-selected="${i === 0}">
      <span class="pal-label">${esc(skill.label)}</span>
      <span class="pal-example">${esc(skill.example)}</span>
    </button>`).join("");

  paletteIndex = 0;
}

async function openPalette() {
  $("paletteOverlay").hidden = false;
  $("paletteInput").value = "";
  await loadSkills().catch(() => {});
  renderPalette();
  $("paletteInput").focus();
}

function closePalette() {
  $("paletteOverlay").hidden = true;
  $("input").focus();
}

$("btnPalette").addEventListener("click", openPalette);
$("paletteOverlay").addEventListener("click", (event) => {
  if (event.target === $("paletteOverlay")) closePalette();
});
$("paletteInput").addEventListener("input", (e) => renderPalette(e.target.value));

$("paletteList").addEventListener("click", (event) => {
  const item = event.target.closest("[data-send-text]");
  if (!item) return;
  closePalette();
  send(item.dataset.sendText);
});

$("paletteInput").addEventListener("keydown", (event) => {
  const items = [...document.querySelectorAll(".pal-item")];
  if (!items.length) return;

  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    items[paletteIndex]?.setAttribute("aria-selected", "false");
    paletteIndex = (paletteIndex + (event.key === "ArrowDown" ? 1 : -1)
                    + items.length) % items.length;
    const next = items[paletteIndex];
    next.setAttribute("aria-selected", "true");
    next.scrollIntoView({ block: "nearest" });
  } else if (event.key === "Enter") {
    event.preventDefault();
    const text = items[paletteIndex]?.dataset.sendText;
    if (text) { closePalette(); send(text); }
  }
});

/* Ctrl+K и Esc работают везде, включая поле ввода */
document.addEventListener("keydown", (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key === "k") {
    event.preventDefault();
    $("paletteOverlay").hidden ? openPalette() : closePalette();
  }
  if (event.key === "Escape") {
    if (!$("paletteOverlay").hidden) closePalette();
    else if (!$("sheetWrap").hidden) closeSheet();
    // Меню профиля тоже должно закрываться: иначе с клавиатуры
    // из него не выйти — ничем, кроме клика мышью по пустому месту.
    else if (!$("profileMenu").hidden) toggleProfileMenu(false);
  }
});

// ─── 6. Панель данных ───────────────────────────────────────

const SHEETS = {
  dashboard: { title: "Я и Нора", render: renderDashboard },
  memory:    { title: "Что Нора помнит", render: renderMemory },
  reminders: { title: "Напоминания", render: renderReminders },
  notes:     { title: "Заметки", render: renderNotes },
  shopping:  { title: "Список покупок", render: renderShopping },
};

async function openSheet(name) {
  const sheet = SHEETS[name];
  if (!sheet) return;
  $("sheetTitle").textContent = sheet.title;
  $("sheetBody").innerHTML = `<p class="empty">Загружаю…</p>`;
  $("sheetWrap").hidden = false;
  try {
    await sheet.render();
  } catch (error) {
    /* Без этого панель навсегда оставалась с надписью «Загружаю…»:
       при 401, 500 или обрыве сети заглушка не заменялась ничем,
       и повторные клики по показателям лишь переписывали её тем же
       текстом. Закрыть можно было только крестиком. */
    $("sheetBody").innerHTML =
      `<p class="empty">Не получилось загрузить: ${esc(error.message)}</p>`;
  }
}

function closeSheet() {
  $("sheetWrap").hidden = true;
  $("input").focus();
}

$("sheetClose").addEventListener("click", closeSheet);
$("sheetWrap").addEventListener("click", (event) => {
  if (event.target === $("sheetWrap")) closeSheet();
});

document.querySelectorAll("[data-open]").forEach((button) => {
  button.addEventListener("click", () => openSheet(button.dataset.open));
});

function updateAchievements(achievements) {
  if (!achievements) return;
  const done = achievements.filter((a) => a.done).length;
  setCount("sDone", done);

  /* Поздравляем только что открытые: счётчик мог прийти и по
     возврату из панели, и тогда всплывашка была бы лишней. */
  achievements.filter((a) => a.just_unlocked).forEach((a) => {
    toast(a.icon, `Достижение: ${a.name}`, a.desc, "ach");
  });
}

async function renderDashboard() {
  const data = await api("/api/dashboard");
  updateAchievements(data.achievements);
  setCount("sStreak", data.streak);

  const moodScore = data.mood.filter((p) => p.score !== 0);
  const avg = moodScore.length
    ? moodScore.reduce((sum, p) => sum + p.score, 0) / moodScore.length : 0;

  $("sheetBody").innerHTML = `
    ${moodChart(data.mood)}
    <div>
      <h4 style="margin:0 0 8px">Что я заметила</h4>
      ${data.insights.map((i) => `
        <div class="card" style="margin-bottom:8px">
          <h4>${esc(i.icon)} ${esc(i.title)}</h4>
          <p>${esc(i.text)}</p>
        </div>`).join("")}
    </div>
    <div>
      <h4 style="margin:0 0 8px">Достижения</h4>
      <div class="ach-grid">
        ${data.achievements.map(achievementCard).join("")}
      </div>
    </div>
    <div class="sheet-actions">
      <button class="btn accent" id="btnExport">⬇ Сохранить память</button>
      <button class="btn" id="btnImport">⬆ Загрузить память</button>
      <button class="btn" id="btnTranscript">💬 Сохранить переписку</button>
      <input type="file" id="importFile" accept="application/json" hidden>
    </div>`;

  $("btnExport").addEventListener("click", exportMemory);
  $("btnImport").addEventListener("click", () => $("importFile").click());
  $("importFile").addEventListener("change", importMemory);
  $("btnTranscript").addEventListener("click", exportTranscript);
}

function achievementCard(item) {
  return `
    <div class="ach ${item.done ? "done" : ""}">
      <div class="ach-icon">${esc(item.icon)}</div>
      <div class="ach-text">
        <b>${esc(item.name)}</b>
        <small>${esc(item.desc)}</small>
        <div class="bar"><i style="width:${item.percent}%"></i></div>
      </div>
    </div>`;
}

/* График настроения на SVG: внешняя библиотека не нужна, а линия
   строится по данным с сервера. */
function moodChart(points) {
  if (points.length < 2) {
    return `<div class="empty"><span class="big">🌤</span>
      Поговорите ещё немного — и я начну отмечать ваше настроение.</div>`;
  }

  const width = 600;
  const height = 130;
  const stepX = width / (points.length - 1);
  /* Ось Y: от -1 (грустно) внизу до +1 (отлично) вверху. Ноль — в середине. */
  const toY = (score) => height / 2 - (score * height / 2) * 0.92;

  const pointsStr = points
    .map((p, i) => `${(i * stepX).toFixed(1)},${toY(p.score).toFixed(1)}`)
    .join(" ");

  const area = `${pointsStr} ${width},${height} 0,${height}`;
  const last = points[points.length - 1];

  return `
    <div>
      <div class="mood-chart">
        <svg class="mood-line" viewBox="0 0 ${width} ${height}"
             preserveAspectRatio="none" aria-label="График настроения">
          <defs>
            <linearGradient id="moodFill" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stop-color="hsl(var(--accent-h) 92% 66% / .45)"/>
              <stop offset="100%" stop-color="hsl(var(--accent-h) 92% 66% / 0)"/>
            </linearGradient>
          </defs>
          <line x1="0" y1="${height / 2}" x2="${width}" y2="${height / 2}"
                stroke="currentColor" opacity=".16" stroke-dasharray="4 5"/>
          <polygon points="${area}" fill="url(#moodFill)"/>
          <polyline points="${pointsStr}" fill="none"
                    stroke="hsl(var(--accent-h) 92% 66%)" stroke-width="2.5"
                    stroke-linejoin="round" stroke-linecap="round"/>
        </svg>
        <div class="mood-axis">
          <span style="top:4px">отлично</span>
          <span style="top:calc(50% - 6px)">нормально</span>
          <span style="bottom:2px">устало</span>
        </div>
      </div>
      <div class="mood-legend">
        <span>${esc(last.icon)} Сейчас: <b>${esc(last.mood)}</b></span>
        <span class="muted">· ${points.length} последних реплик</span>
      </div>
    </div>`;
}

/* Для списков памяти нужен способ достать их содержимое: ядро
   держит заметки и покупки в brain, а отдельных эндпоинтов нет.
   Показываем то, что Нора сама помнит через диалог. */
async function renderMemory() {
  const history = await api("/api/history?limit=200");
  const facts = history.filter((h) => h.who === "user" && h.intent === "memory");

  $("sheetBody").innerHTML = `
    <p class="muted" style="margin:0;font-size:13px">
      Скажите Норе «запомни, что меня зовут …» — и это появится здесь
      и переживёт перезапуск.
    </p>
    ${facts.length
      ? facts.map((f) => `
          <div class="row">
            <span>🧠</span>
            <div class="row-text">${esc(f.text)}</div>
          </div>`).join("")
      : `<div class="empty"><span class="big">🧠</span>
           Пока пусто. Попросите Нору что-нибудь запомнить.</div>`}`;
}

async function renderReminders() {
  const data = await api("/api/reminders");

  $("sheetBody").innerHTML = `
    <p class="muted" style="margin:0;font-size:13px">
      Скажите «напомни через 10 минут выпить воду» — напоминание придёт
      сюда само.
    </p>
    ${data.list.length
      ? data.list.map((r) => `
          <div class="row">
            <span>⏰</span>
            <div class="row-text">
              ${esc(r.text)}
              <div class="row-time">${esc(r.at)}${r.repeat ? " · повтор" : ""}</div>
            </div>
            <button class="row-del" data-del="${r.id}"
                    aria-label="Удалить">✕</button>
          </div>`).join("")
      : `<div class="empty"><span class="big">⏰</span>
           Активных напоминаний нет.</div>`}`;

  $("sheetBody").querySelectorAll("[data-del]").forEach((button) => {
    button.addEventListener("click", async () => {
      await api(`/api/reminders/${button.dataset.del}`, { method: "DELETE" });
      renderReminders();
      setCount("sRem", $("sheetBody").querySelectorAll("[data-del]").length);
    });
  });
}

/* Заметки и покупки Нора хранит в памяти, но отдаёт их только через
   диалог. Поэтому здесь честная подсказка, а не пустой список. */
function listHint(icon, title, hint, examples) {
  return `
    <div class="empty">
      <span class="big">${icon}</span>
      <b>${esc(title)}</b>
      <p style="margin:8px 0 12px">${esc(hint)}</p>
      <div class="sheet-actions" style="justify-content:center">
        ${examples.map((text) => `
          <button class="btn" data-quick="${esc(text)}">${esc(text)}</button>`).join("")}
      </div>
    </div>`;
}

async function renderNotes() {
  $("sheetBody").innerHTML = listHint(
    "📝", "Заметки",
    "Нора складывает их в память и достаёт по запросу «мои записи».",
    ["запиши купить кофе", "что я умею"]);
  bindQuick();
}

async function renderShopping() {
  $("sheetBody").innerHTML = listHint(
    "🛒", "Список покупок",
    "Скажите «добавь в список покупок хлеб» — и Нора запомнит.",
    ["добавь в список покупок хлеб", "что купить"]);
  bindQuick();
}

function bindQuick() {
  $("sheetBody").querySelectorAll("[data-quick]").forEach((button) => {
    button.addEventListener("click", () => {
      closeSheet();
      send(button.dataset.quick);
    });
  });
}

function exportMemory() {
  const token = sessionStorage.getItem("noraToken");
  /* Скачивание через обычную ссылку: fetch не подходит, браузер
     сам предложит сохранить файл. */
  const link = document.createElement("a");
  link.href = "/api/export" + (token ? `?token=${encodeURIComponent(token)}` : "");
  link.download = "";
  link.click();
  toast("⬇", "Память выгружена", "Файл сохранён в загрузки");
}

/* Переписка в обычный текст: её можно открыть где угодно и
   показать на конференции, в отличие от JSON с памятью. */
function exportTranscript() {
  const token = sessionStorage.getItem("noraToken");
  const link = document.createElement("a");
  link.href = "/api/transcript" + (token ? `?token=${encodeURIComponent(token)}` : "");
  link.download = "";
  document.body.append(link);
  link.click();
  link.remove();
  toast("💬", "Переписка выгружена", "Текстовый файл в загрузках");
}

function importMemory(event) {
  const file = event.target.files?.[0];
  if (!file) return;
  const reader = new FileReader();
  reader.onload = async () => {
    try {
      await api("/api/import", {
        method: "POST",
        body: JSON.stringify({ memory: reader.result }),
      });
      toast("⬆", "Память загружена", "Факты, заметки и история восстановлены");
      refreshStatus();
      openSheet("dashboard");
    } catch (error) {
      toast("⚠️", "Не получилось загрузить", error.message);
    } finally {
      event.target.value = "";
    }
  };
  reader.readAsText(file);
}

// ─── 7. Поток событий ───────────────────────────────────────

/* Поток событий.

   Комментарий выше утверждал, что напоминание не теряется при обрыве
   связи. На деле это было не так: при ошибке источник закрывался и
   создавался новый, а браузер передаёт заголовок Last-Event-ID только
   при автопереподключении того же экземпляра. Новый запрос уходил с
   last=0, сервер отдавал весь буфер, и пользователь получал лавину
   повторных тостов за всё прошедшее время.

   Теперь позиция передаётся явно в ?last=, а самому браузеру дано
   переподключаться самостоятельно: close() здесь не вызывается. */
function connectStream() {
  if (!("EventSource" in window)) return;

  const token = sessionStorage.getItem("noraToken");
  const params = new URLSearchParams();
  if (token) params.set("token", token);
  if (state.lastEventId) params.set("last", String(state.lastEventId));
  const source = new EventSource("/api/stream?" + params.toString());

  const remember = (event) => {
    const n = Number(event.lastEventId);
    if (Number.isFinite(n) && n > 0) state.lastEventId = n;
  };

  source.addEventListener("status", (event) => {
    const data = JSON.parse(event.data);
    remember(event);
    $("clock").title = `Сейчас ${data.time}`;
  });

  source.addEventListener("reminder", (event) => {
    const data = JSON.parse(event.data);
    remember(event);
    toast("⏰", data.text || "Напоминание", "Пора!", "");
    // Раньше озвучивалось безусловно, и Нора говорила вслух при
    // выключенной кнопке 🔈 — ровно то, ради чего её и выключают.
    if (state.tts) speak(data.text);
    refreshStatus();
  });

  source.addEventListener("achievement", (event) => {
    const data = JSON.parse(event.data);
    remember(event);
    toast(data.icon, `Достижение: ${data.name}`, data.desc, "ach");
    // Передаём список: без аргумента updateAchievements выходит сразу
    // и счётчик достижений не обновлялся до перезагрузки страницы.
    refreshStatus();
  });

  /* Сервер недоступен — тихо переподключаемся и не пугаем пользователя
     сообщением: ассистент часто спит, пока телефон заряжается.
     close() не вызываем — этим мы ломали Last-Event-ID. */
  source.addEventListener("error", () => {
    /* Браузер переподключится сам и пришлёт Last-Event-ID. */
  });
}

// ─── 8. Голос и озвучка ─────────────────────────────────────

function speak(text) {
  if (!("speechSynthesis" in window)) return;
  speechSynthesis.cancel();
  const part = new SpeechSynthesisUtterance(text.slice(0, 400));
  part.lang = "ru-RU";
  part.rate = 1.03;
  speechSynthesis.speak(part);
}

function setupTts() {
  const button = $("btnTts");
  button.setAttribute("aria-pressed", String(state.tts));
  button.textContent = state.tts ? "🔊" : "🔈";
  button.addEventListener("click", () => {
    state.tts = !state.tts;
    save("noraTts", state.tts ? "1" : "0");
    button.setAttribute("aria-pressed", String(state.tts));
    button.textContent = state.tts ? "🔊" : "🔈";
    if (!state.tts && "speechSynthesis" in window) speechSynthesis.cancel();
  });
}

function setupMic() {
  const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  const button = $("mic");

  if (!Recognition) {
    /* Браузер не умеет распознавать речь. Кнопку прячем, чтобы не
       предлагать то, что не сработает. */
    button.hidden = true;
    return;
  }

  const recognition = new Recognition();
  recognition.lang = "ru-RU";
  recognition.interimResults = false;
  recognition.maxAlternatives = 1;

  recognition.addEventListener("result", (event) => {
    const text = event.results[0][0].transcript;
    $("input").value = text;
    send(text);
  });

  recognition.addEventListener("end", () => button.classList.remove("listening"));
  recognition.addEventListener("error", () => {
    button.classList.remove("listening");
    toast("🎤", "Не расслышала", "Попробуйте ещё раз");
  });

  button.addEventListener("click", () => {
    if (button.classList.contains("listening")) {
      recognition.stop();
      return;
    }
    try {
      recognition.start();
      button.classList.add("listening");
      toast("🎤", "Слушаю…", "Скажите что-нибудь");
    } catch {
      /* Уже слушает: повторный клик игнорируем. */
    }
  });
}

/* ─── Запуск ──────────────────────────────────────────────── */

/* Service worker не регистрируется: вместе с манифестом он заставлял
   браузер показывать баннер «установить приложение» при каждом
   переходе на страницу. Файлы sw.js и manifest.json оставлены на
   месте — если понадобится офлайн-режим, их достаточно включить
   обратно. */

/* Ранее зарегистрированный worker сам себя не удалит: пока он числится
   в браузере, он продолжает управлять страницей и хранит старый кэш.
   Поэтому один раз гасим всё, что было установлено раньше. */
async function dropOldServiceWorkers() {
  if (!("serviceWorker" in navigator)) return;
  try {
    const workers = await navigator.serviceWorker.getRegistrations();
    await Promise.all(workers.map((w) => w.unregister()));
    if (workers.length) {
      const keys = await caches.keys();
      await Promise.all(keys.map((key) => caches.delete(key)));
    }
  } catch {
    /* Браузер запретил — просто живём без офлайн-кэша. */
  }
}

async function loadHistory() {  try {
    const history = await api("/api/history?limit=30");
    history.forEach((item) => {
      addMessage(item.who, item.text,
                 item.who === "bot" ? (item.intent || "") : "");
    });
  } catch {
    /* Пустой чат — тоже рабочее состояние. */
  }
}

async function boot() {
  setupTts();
  setupMic();
  dropOldServiceWorkers();
  connectStream();
  await Promise.all([refreshStatus(), loadHistory(), loadProfile()]);
  await api("/api/dashboard")
    .then((d) => { updateAchievements(d.achievements);
                   setCount("sStreak", d.streak); })
    .catch(() => {});
  $("input").focus();
}

boot();
