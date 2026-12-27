// Единая точка инициализации Supabase-клиента.
//
// Подключается ПЕРВЫМ, до auth.js. Создаёт один экземпляр
// window.supabase и больше никого не инициализирует — иначе в
// localStorage накапливается несколько сессий, и пользователь,
// вошедший на одной странице, остаётся гостем на другой.
//
// Ключи берутся из настроек проекта Supabase → Settings → API:
//   Project URL        — https://<project-ref>.supabase.co
//   Project API Key    — anon / publishable key (sb_publishable_...)
// Service-ключ сюда НЕ кладём — он должен быть только на сервере.

(function () {
    'use strict';

    const SUPABASE_URL = 'https://xtryizvnxgshcwpsfttb.supabase.co';
    const SUPABASE_ANON_KEY = 'sb_publishable_SYu3Q9bo8h3to5GTUmYcKA_wH7g4POd';

    /* ── Проверка, что CDN supabase-js загрузился ──────────────── */
    if (typeof window.supabase === 'undefined' ||
        typeof window.supabase.createClient !== 'function') {

        const msg = '[supabaseClient] CDN supabase-js не загружен. ' +
            'Проверьте подключение: ' +
            '<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2">';

        console.error(msg);
        window.VB_SupabaseError = msg;
        return;
    }

    /* ── Создаём клиент ────────────────────────────────────────── */
    // «Запомнить меня»: сессия живёт в localStorage (надолго) или в
    // sessionStorage (до закрытия вкладки). Галка login.html пишет
    // флаг nora_remember, этот storage читает его при каждой записи.
    const REMEMBER_KEY = 'nora_remember';
    const isRemembered = () => {
        try { return window.localStorage.getItem(REMEMBER_KEY) !== 'false'; }
        catch (e) { return true; }
    };
    const authStorage = {
        getItem(key) {
            try {
                const v = window.localStorage.getItem(key);
                return v !== null ? v : window.sessionStorage.getItem(key);
            } catch (e) { return null; }
        },
        setItem(key, value) {
            try {
                (isRemembered() ? window.localStorage : window.sessionStorage)
                    .setItem(key, value);
            } catch (e) {}
        },
        removeItem(key) {
            try {
                window.localStorage.removeItem(key);
                window.sessionStorage.removeItem(key);
            } catch (e) {}
        }
    };

    let client;
    try {
        client = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
            auth: {
                persistSession: true,
                autoRefreshToken: true,
                detectSessionInUrl: true,
                storage: authStorage,
            },
        });
    } catch (e) {
        const msg = '[supabaseClient] Ошибка при создании клиента: ' + e.message;
        console.error(msg);
        window.VB_SupabaseError = msg;
        return;
    }

    /* ── Проверяем, что клиент живой ───────────────────────────── */
    if (!client || typeof client.auth === 'undefined') {
        const msg = '[supabaseClient] Клиент создан, но auth недоступен. ' +
            'Проверьте версию supabase-js и ключ.';
        console.error(msg);
        window.VB_SupabaseError = msg;
        return;
    }

    /* ── Публикуем один экземпляр ──────────────────────────────── */
    // Старые файлы могли объявить свою переменную supabase —
    // перезаписываем, чтобы все страницы работали с одним клиентом.
    window.supabase = client;
    window.VB_SupabaseError = null;
    window.VB_SupabaseUnreachable = false;

    /* По адресу может не быть проекта (тогда fetch падает с «Failed to
       fetch») или он приостановлен. Проверяем один раз и сообщаем формам. */
    if (typeof window.fetch === 'function') {
        try {
            window.fetch(SUPABASE_URL + '/auth/v1/health', {
                headers: { apikey: SUPABASE_ANON_KEY },
            }).then(function (r) {
                if (!r.ok) throw new Error('HTTP ' + r.status);
            }).catch(function () {
                window.VB_SupabaseUnreachable = true;
                console.error('[supabaseClient] Проект недоступен: ' + SUPABASE_URL +
                    ' — проверьте SUPABASE_URL в supabaseClient.js');
                if (typeof window.VB_onSupabaseUnreachable === 'function') {
                    window.VB_onSupabaseUnreachable();
                }
            });
        } catch (e) {}
    }

    console.log('[supabaseClient] Клиент готов: ' + SUPABASE_URL);
})();