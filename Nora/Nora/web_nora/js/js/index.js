(function () {
    'use strict';

    const K = {
        SUB: 'nora_sub',
        MUSIC: 'nora_music',
        NOTES: 'nora_notes',
        SHOP: 'nora_shop',
        REMINDERS: 'nora_reminders',
        CALENDAR: 'nora_calendar',
        MOOD: 'nora_mood',
        STREAK: 'nora_streak'
    };

    const $ = (id) => document.getElementById(id);
    const todayKey = () => {
        const d = new Date();
        const pad = (n) => String(n).padStart(2, '0');
        return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
    };

    const storage = {
        get(k, def) {
            try {
                const raw = localStorage.getItem(k);
                return raw === null ? def : JSON.parse(raw);
            } catch { return def; }
        },
        set(k, v) {
            try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {}
        }
    };

    const toast = (msg) => {
        let t = $('nora-toast');
        if (!t) {
            t = document.createElement('div');
            t.id = 'nora-toast';
            t.className = 'nora-toast';
            document.body.appendChild(t);
        }
        t.textContent = msg;
        t.classList.add('show');
        clearTimeout(t._timer);
        t._timer = setTimeout(() => t.classList.remove('show'), 2500);
    };

    /* ВАЖНО: window.prompt обязан вызываться как метод объекта window.
       Прежний вариант «(w.prompt || prompt)(label, def)» отрывал функцию
       от получателя: в strict-режиме this === undefined, и браузер бросал
       «TypeError: Illegal invocation». */
    const promptSimple = (label, def = '') => {
        if (typeof window.prompt !== 'function') return null;
        const v = window.prompt(label, def);
        return v === null ? null : String(v);
    };

    const widget = (icon, title, value, hint, actions) => {
        const actHtml = (actions || []).map(a =>
            '<button class="vb-widget__btn" data-act="' + (a.act || '') + '">' +
            (typeof a.icon === 'string' ? a.icon + ' ' : '') + (a.label || '') +
            '</button>'
        ).join('');
        return '<div class="vb-widget">' +
            '<div class="vb-widget__head">' +
            '<span class="vb-widget__icon">' + icon + '</span>' +
            '<span class="vb-widget__title">' + title + '</span>' +
            '</div>' +
            '<div class="vb-widget__value">' + value + '</div>' +
            (hint ? '<span class="vb-widget__hint">' + hint + '</span>' : '') +
            (actHtml ? '<div class="vb-widget__actions">' + actHtml + '</div>' : '') +
            '</div>';
    };

    const render = () => {
        const sub = storage.get(K.SUB, { tier: 'free', status: 'active', expires: null });
        const music = storage.get(K.MUSIC, { connected: false, provider: '', volume: 50 });
        const notes = storage.get(K.NOTES, []);
        const shop = storage.get(K.SHOP, []);
        const reminders = storage.get(K.REMINDERS, []);
        const calendar = storage.get(K.CALENDAR, []);
        const mood = storage.get(K.MOOD, { history: [], current: null });
        const streak = storage.get(K.STREAK, { count: 0, last: null });

        const today = todayKey();
        const pendingRem = reminders.filter(r => !r.done && (!r.date || r.date === today)).length;
        const pendingShop = shop.filter(i => !i.bought).length;
        const todayEvents = calendar.filter(e => e.date === today).length;
        const recentMood = mood.current;

        const subVal = sub.tier === 'free' ? 'Free' : (sub.tier === 'pro' ? 'Pro' : sub.tier);

        const musicVal = music.connected
            ? (music.provider + ' • ' + (music.playing ? '▶' : '⏸'))
            : 'Не подключено';

        const moodVal = recentMood ? recentMood.emoji + ' ' + recentMood.text : '—';

        const html =
            widget('👤', 'Аккаунт', subVal, sub.tier === 'free' ? 'Бесплатный план' : 'Активен', [
                { act: 'logout', icon: '🚪', label: 'Выйти' }
            ]) +
            widget('🎵', 'Музыка', musicVal, music.connected ? music.provider : 'Подключить сервис', [
                { act: 'connect_music', icon: '🔗', label: 'Подключить' },
                { act: 'music_play', icon: '▶', label: 'Играть' }
            ]) +
            widget('📝', 'Заметки', notes.length, 'Заметок в дневнике', [
                { act: 'add_note', icon: '+', label: 'Добавить' },
                { act: 'open_notes', icon: '👁', label: 'Все' }
            ]) +
            widget('🛒', 'Покупки', pendingShop, 'Товаров в списке', [
                { act: 'add_shop', icon: '+', label: 'Добавить' }
            ]) +
            widget('⏰', 'Напоминания', pendingRem, 'Активных', [
                { act: 'add_reminder', icon: '+', label: 'Добавить' },
                { act: 'open_reminders', icon: '👁', label: 'Все' }
            ]) +
            widget('📅', 'Календарь', todayEvents, 'Сегодня', [
                { act: 'add_event', icon: '+', label: 'Событие' }
            ]) +
            widget('😊', 'Настроение', moodVal, 'Как вы себя чувствуете?', [
                { act: 'set_mood', icon: '✏', label: 'Изменить' }
            ]) +
            widget('🔥', 'Серия', streak.count + ' дней', 'Дней подряд', []);

        const grid = $('vb-widgets');
        if (grid) grid.innerHTML = html;
    };

    const updateStreak = () => {
        const s = storage.get(K.STREAK, { count: 0, last: null });
        const tk = todayKey();
        if (s.last === tk) return;
        const yesterday = new Date();
        yesterday.setDate(yesterday.getDate() - 1);
        const pad = (n) => String(n).padStart(2, '0');
        const yk = yesterday.getFullYear() + '-' + pad(yesterday.getMonth() + 1) + '-' + pad(yesterday.getDate());
        /* Если вчера уже был — плюс один, иначе — сброс до 1 */
        s.count = s.last === yk ? s.count + 1 : 1;
        s.last = tk;
        storage.set(K.STREAK, s);
    };

    const connectMusic = () => {
        const proms = ['Spotify', 'Яндекс.Музыка', 'Apple Music', 'VK', 'SoundCloud'];
        const msg = 'Выберите музыкальный сервис:\n' + proms.map((p, i) => (i + 1) + '. ' + p).join('\n');
        const ch = promptSimple(msg, '1');
        if (ch === null) return;
        const idx = parseInt(ch, 10) - 1;
        if (isNaN(idx) || idx < 0 || idx >= proms.length) { toast('Сервис не выбран'); return; }
        const m = storage.get(K.MUSIC, { connected: false, provider: '', volume: 50 });
        m.connected = true;
        m.provider = proms[idx];
        storage.set(K.MUSIC, m);
        toast('Музыка подключена: ' + m.provider);
        render();
    };

    const toggleMusic = () => {
        const m = storage.get(K.MUSIC, { connected: false, provider: '', volume: 50 });
        if (!m.connected) { toast('Сначала подключите музыку'); return; }
        m.playing = !m.playing;
        if (m.playing && !m.current) m.current = 'Трек #' + Math.floor(Math.random() * 9999 + 1);
        if (!m.playing) m.current = null;
        storage.set(K.MUSIC, m);
        render();
    };

    const addNote = () => {
        const t = promptSimple('Новая заметка:');
        if (!t || !t.trim()) return;
        const notes = storage.get(K.NOTES, []);
        notes.unshift({ id: Date.now(), text: t.trim(), date: new Date().toISOString() });
        storage.set(K.NOTES, notes);
        toast('Заметка сохранена');
        render();
    };

    const openNotes = () => {
        const notes = storage.get(K.NOTES, []);
        if (!notes.length) { toast('Заметок пока нет'); return; }
        const text = notes.map(n => '• ' + n.text).join('\n');
        alert('Ваши заметки:\n\n' + text);
    };

    const addShopItem = () => {
        const name = promptSimple('Товар:');
        if (!name || !name.trim()) return;
        const qtyStr = promptSimple('Количество:', '1');
        const qty = qtyStr && parseInt(qtyStr, 10) > 0 ? parseInt(qtyStr, 10) : 1;
        const shop = storage.get(K.SHOP, []);
        shop.unshift({ id: Date.now(), name: name.trim(), qty: qty, bought: false });
        storage.set(K.SHOP, shop);
        toast('Товар добавлен');
        render();
    };

    const addReminder = () => {
        const text = promptSimple('Что напомнить?');
        if (!text || !text.trim()) return;
        const when = promptSimple('Когда? (например: 15:30 или через 10 мин)');
        if (!when) return;
        const rem = storage.get(K.REMINDERS, []);
        rem.unshift({
            id: Date.now(),
            text: text.trim(),
            when: when.trim(),
            date: todayKey(),
            done: false
        });
        storage.set(K.REMINDERS, rem);
        toast('Напоминание установлено');
        render();
    };

    const openReminders = () => {
        const rem = storage.get(K.REMINDERS, []);
        const active = rem.filter(r => !r.done);
        if (!active.length) { toast('Напоминаний нет'); return; }
        alert('Активные напоминания:\n' + active.map(r => '• ' + r.when + ' — ' + r.text).join('\n'));
    };

    const addEvent = () => {
        const name = promptSimple('Событие:');
        if (!name || !name.trim()) return;
        const dateStr = promptSimple('Дата (ГГГГ-ММ-ДД):', todayKey());
        if (!dateStr) return;
        const cal = storage.get(K.CALENDAR, []);
        cal.unshift({ id: Date.now(), name: name.trim(), date: dateStr.trim() });
        storage.set(K.CALENDAR, cal);
        toast('Событие добавлено');
        render();
    };

    const MOODS = [
        { emoji: '😊', text: 'Отлично' },
        { emoji: '🙂', text: 'Хорошо' },
        { emoji: '😐', text: 'Нормально' },
        { emoji: '😔', text: 'Плохо' },
        { emoji: '😢', text: 'Очень плохо' }
    ];

    const setMood = () => {
        const msg = 'Как вы себя чувствуете?\n' + MOODS.map((m, i) => (i + 1) + '. ' + m.emoji + ' ' + m.text).join('\n');
        const ch = promptSimple(msg, '1');
        if (ch === null) return;
        const idx = parseInt(ch, 10) - 1;
        if (isNaN(idx) || idx < 0 || idx >= MOODS.length) { toast('Выбор не распознан'); return; }
        const mood = storage.get(K.MOOD, { history: [], current: null });
        mood.current = MOODS[idx];
        mood.history.unshift({ ...MOODS[idx], date: new Date().toISOString() });
        storage.set(K.MOOD, mood);
        toast('Настроение: ' + MOODS[idx].emoji + ' ' + MOODS[idx].text);
        render();
    };

    const logout = async () => {
        await VB_Auth.logout();
    };

    const onWidgetClick = (e) => {
        const btn = e.target.closest('.vb-widget__btn');
        if (!btn) return;
        const act = btn.dataset.act;
        const map = {
            logout,
            connect_music: connectMusic,
            music_play: toggleMusic,
            add_note: addNote,
            open_notes: openNotes,
            add_shop: addShopItem,
            add_reminder: addReminder,
            open_reminders: openReminders,
            add_event: addEvent,
            set_mood: setMood
        };
        const fn = map[act];
        if (fn) fn();
    };

    /* ── Индикатор "Нора слушает" ─────────────────────────────── */
    const initListener = () => {
        const dot = $('vb-listening-dot');
        const btn = $('vb-listen-btn');
        if (!dot || !btn) return;

        let listening = false;

        const toggle = () => {
            listening = !listening;
            dot.classList.toggle('on', listening);
            btn.classList.toggle('on', listening);
            if (listening) {
                toast('Нора слушает… Говорите после тона');
                /* TODO: здесь можно подключить Web Speech API */
                setTimeout(() => {
                    listening = false;
                    dot.classList.remove('on');
                    btn.classList.remove('on');
                    toast('Слушаю выключено');
                }, 8000);
            }
        };

        btn.addEventListener('click', toggle);

        /* Автоматическая активация по wake word (заглушка):
           в реальном режиме здесь будет Web Speech API.
           Прежняя скрытая <form> в document.body не использовалась
           и удалена. */
    };

    /* ── Главная инициализация ─────────────────────────────────── */
    const init = async () => {
        updateStreak();

        const user = await VB_Auth.requireAuth();
        if (!user) return;

        const greet = $('vb-greeting');
        const msg = $('vb-welcome-msg');

        const name = user.user_metadata?.name || user.email?.split('@')[0] || 'сэр';
        if (greet) greet.textContent = 'Привет, ' + name;
        if (msg) msg.textContent = 'Вы вошли как ' + name + ' (' + user.email + ')';

        render();
        initListener();

        const grid = $('vb-widgets');
        if (grid) grid.addEventListener('click', onWidgetClick);

        const logoutBtn = $('vb-logout');
        if (logoutBtn) logoutBtn.addEventListener('click', logout);
    };

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', init);
    } else {
        init();
    }
})();
