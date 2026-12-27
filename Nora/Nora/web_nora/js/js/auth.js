/* Аутентификация Supabase для всех страниц сайта.
 *
 * Раньше здесь не было двух вещей, из-за которых сайт не работал:
 *
 *  1. Объекта VB_Auth. Его вызывал index.html (VB_Auth.requireAuth(),
 *     VB_Auth.logout()), но он нигде не был объявлен — каждая загрузка
 *     главной падала с «ReferenceError: VB_Auth is not defined».
 *
 *  2. Настоящих запросов к Supabase. Вместо них стоял
 *     setTimeout на 1500 мс и сообщение «Вход выполнен! (Демо-режим)»:
 *     вход «срабатывал», но никого не авторизовывал.
 *
 * Экземпляр клиента создаёт supabaseClient.js и кладёт его в
 * window.supabase. Здесь мы его только используем, второй раз
 * не создаём — иначе появились бы две сессии в localStorage.
 */
(function () {
    'use strict';

    /* Класс, который включает спиннер. В CSS спиннер показывается
       только при .vb-lgn-submit.vb-lgn-loading, а раньше вешался
       голый loading — кнопка блокировалась, но не показывала
       признака активности. */
    const LOADING = 'vb-lgn-loading';

    function client() {
        return window.supabase || null;
    }

    function noClient() {
        return {
            ok: false,
            error: 'Не удалось подключиться к серверу. Проверьте интернет.'
        };
    }

    /* Supabase возвращает { data, error }, а не бросает исключения.
       Приводим к одному виду, чтобы вызывающим не пришлось знать
       про эту особенность. */
    function unwrap(result, okMessage) {
        if (result && result.error) {
            return { ok: false, error: humanize(result.error) };
        }
        return { ok: true, message: okMessage, data: result && result.data };
    }

    /* Сообщения Supabase на английском. Переводим самые частые. */
    function humanize(err) {
        const code = String(err?.error_code || err?.code || '');
        const text = String(err?.message || err || '');
        const map = [
            ['Invalid login credentials', 'Неверный email или пароль'],
            ['Email not confirmed', 'Почта не подтверждена'],
            ['email_not_confirmed', 'Почта не подтверждена. Откройте почту и перейдите по ссылке из письма.'],
            ['User already registered', 'Такой аккаунт уже есть'],
            ['Password should be at least', 'Пароль слишком короткий'],
            ['Unable to validate email', 'Некорректный email'],
            ['Token has expired or is invalid', 'Код устарел, запросите новый'],
            ['rate limit', 'Слишком много попыток, подождите'],
            ['over_email_send_rate_limit', 'Слишком много попыток, подождите'],
            ['signup_disabled', 'Регистрация отключена'],
            ['invalid_request', 'Некорректный запрос'],
            /* Сетевые сбои: чаще всего неверный SUPABASE_URL в
               supabaseClient.js (проекта по такому адресу нет) или
               нет интернета. Браузеры называют это по-разному. */
            ['Failed to fetch', 'Сервер Supabase недоступен. Проверьте интернет и ' +
                'адрес проекта (SUPABASE_URL) в supabaseClient.js'],
            ['Load failed', 'Сервер Supabase недоступен. Проверьте интернет и ' +
                'адрес проекта (SUPABASE_URL) в supabaseClient.js'],
            ['NetworkError', 'Сервер Supabase недоступен. Проверьте подключение ' +
                'к сети'],
            ['fetch failed', 'Сервер Supabase недоступен. Проверьте интернет и ' +
                'адрес проекта (SUPABASE_URL) в supabaseClient.js'],
            ['retryable', 'Сервер Supabase не ответил. Повторите попытку позже']
        ];
        for (const [needle, human] of map) {
            if (text.includes(needle) || code.includes(needle)) return human;
        }
        return text || 'Произошла ошибка';
    }

    /* Сколько ждём ответа сервера, прежде чем признать, что он не
       отвечает. */
    const TIMEOUT_MS = 15000;

    /* Оборачивает вызов клиента.
     *
     * supabase-js при сетевом сбое (недоступный адрес проекта, нет
     * интернета) не возвращает { error }, а бросает исключение. Раньше
     * обработчики формы делали голый await, поэтому исключение вылетало
     * из них, строка с setLoading(btn, false) не выполнялась, и кнопка
     * оставалась со спиннером навсегда — выглядело как «бесконечная
     * загрузка», хотя сеть просто не отвечала.
     *
     * Здесь любой про rejected или зависший запрос превращается в
     * обычный { data, error }, поэтому вызывающий всегда получает
     * результат и снимает состояние загрузки.
     */
    async function call(fn) {
        let timer;
        try {
            return await Promise.race([
                fn(),
                new Promise((_, reject) => {
                    timer = setTimeout(
                        () => reject(new Error('__vb_timeout__')), TIMEOUT_MS);
                })
            ]);
        } catch (e) {
            const timedOut = e && e.message === '__vb_timeout__';
            return {
                data: null,
                error: {
                    message: timedOut
                        ? 'Сервер не ответил за ' + (TIMEOUT_MS / 1000) +
                          ' с. Проверьте адрес проекта в supabaseClient.js'
                        : 'Не удалось связаться с сервером. Проверьте ' +
                          'интернет и адрес проекта в supabaseClient.js'
                }
            };
        } finally {
            clearTimeout(timer);
        }
    }

    /* Адрес страницы для ссылки Supabase. На file:// он получится
       вида file://… и письмо не сработает — предупреждаем заранее. */
    function isFileProtocol() {
        return location.protocol === 'file:';
    }

    function pageUrl(name) {
        return new URL(name, location.href).href;
    }

    const VB_Auth = {
        /* Главная: без сессии уводим на вход.
         * redirect — если false, не редиректим (нужно для confirm.html,
         * где сессии может не быть, и мы должны остаться на странице кода). */
        async requireAuth(redirect = true) {
            const sb = client();
            if (!sb) return null;
            const { data, error } = await sb.auth.getSession();
            if (error || !data?.session) {
                if (redirect) location.href = 'login.html';
                return null;
            }
            return data.session.user;
        },

        /* Вход и регистрация: уже вошедших — на главную. */
        async redirectIfAuthed() {
            const sb = client();
            if (!sb) return;
            const { data } = await sb.auth.getSession();
            if (data?.session) location.href = 'index.html';
        },

        async login(email, password) {
            const sb = client();
            if (!sb) return noClient();
            return unwrap(
                await call(() => sb.auth.signInWithPassword({ email, password })),
                'Вход выполнен');
        },

        /* «Запомнить меня»: флаг, по которому supabaseClient.js
           выбирает хранилище сессии — localStorage или sessionStorage. */
        setRemember(on) {
            try {
                window.localStorage.setItem(
                    'nora_remember', on ? 'true' : 'false');
            } catch (e) {}
        },

        /* Возвращает needsConfirm: если почту нужно подтвердить,
           уводим на confirm.html, а не на главную. */
        async register(name, email, password) {
            const sb = client();
            if (!sb) return noClient();
            if (isFileProtocol()) {
                return {
                    ok: false,
                    error: 'Откройте сайт по http://, иначе письмо ' +
                        'подтверждения не сможет вернуться в приложение'
                };
            }
            const res = await call(() => sb.auth.signUp({
                email,
                password,
                options: {
                    data: { name },
                    /* Куда вернуть пользователя по ссылке из письма. */
                    emailRedirectTo: pageUrl('index.html')
                }
            }));
            const out = unwrap(res, 'Аккаунт создан');
            if (!out.ok) return out;
            /* На уже занятый email Supabase отвечает «успехом», но без
               session и с пустым identities — письмо при этом НЕ уходит.
               Без этой проверки человек ждал бы код, которого не будет. */
            const user = res.data && res.data.user;
            if (user && Array.isArray(user.identities) &&
                user.identities.length === 0) {
                return {
                    ok: false,
                    error: 'Этот email уже зарегистрирован. Войдите или ' +
                        'нажмите «Забыли пароль?»'
                };
            }
            out.needsConfirm = !res.data?.session;
            return out;
        },

        async logout() {
            const sb = client();
            /* Выход не должен падать, даже если сеть недоступна:
               локальную сессию всё равно сбрасываем и уводим на вход. */
            if (sb) {
                try {
                    await sb.auth.signOut();
                } catch (e) {
                    /* игнорируем: уводим на login.html в любом случае */
                }
            }
            location.href = 'login.html';
        },

        async resetPassword(email) {
            const sb = client();
            if (!sb) return noClient();
            if (isFileProtocol()) {
                return {
                    ok: false,
                    error: 'Открыть сайт по http, иначе ссылка в письме ' +
                        'не сработает'
                };
            }
            return unwrap(
                await call(() => sb.auth.resetPasswordForEmail(email, {
                    redirectTo: pageUrl('login.html')
                })),
                'Письмо отправлено — проверьте почту');
        },

        async verifyCode(email, token) {
            const sb = client();
            if (!sb) return noClient();
            return unwrap(
                await call(() => sb.auth.verifyOtp({
                    email, token, type: 'signup'
                })),
                'Почта подтверждена');
        },

        async resendCode(email) {
            const sb = client();
            if (!sb) return noClient();
            return unwrap(
                await call(() => sb.auth.resend({ type: 'signup', email })),
                'Код отправлен повторно');
        },

        /* Проверяет, что пользователь пришёл по ссылке из письма
         * восстановления пароля (type=recovery в hash или search). */
        isRecoveryLink() {
            const hash = location.hash.replace('#', '');
            const search = location.search.replace('?', '');
            return hash.includes('type=recovery') || search.includes('type=recovery');
        },

        /* Страховка от гонки: supabase-js сам вычищает hash после
         * разбора access_token, поэтому isRecoveryLink() может уже не
         * застать type=recovery. Событие PASSWORD_RECOVERY приходит
         * надёжно — на него и опираемся в форме входа. */
        onPasswordRecovery(cb) {
            const sb = client();
            if (!sb || typeof sb.auth.onAuthStateChange !== 'function') return;
            try {
                sb.auth.onAuthStateChange((event) => {
                    if (event === 'PASSWORD_RECOVERY') cb();
                });
            } catch (e) { /* страховка: не мешаем обычному входу */ }
        },

        /* Обновляет пароль, когда пользователь пришёл по ссылке
         * восстановления. */
        async updatePassword(newPass) {
            const sb = client();
            if (!sb) return noClient();
            if (!newPass || newPass.length < 6) {
                return { ok: false, error: 'Пароль должен быть не менее 6 символов' };
            }
            return unwrap(
                await call(() => sb.auth.updateUser({ password: newPass })),
                'Пароль обновлён');
        }
    };

    window.VB_Auth = VB_Auth;

    /* ─── Показ ошибок и загрузки ───────────────────────────── */

    function showError(el, message) {
        if (!el) return;
        el.textContent = message;
        el.style.display = 'block';
        el.classList.remove('vb-reg-success');
        el.classList.add('vb-lgn-error');
    }

    function showSuccess(el, message) {
        if (!el) return;
        el.textContent = message;
        el.style.display = 'block';
        el.classList.remove('vb-lgn-error');
        el.classList.add('vb-reg-success');
    }

    function clearError(el) {
        if (!el) return;
        el.textContent = '';
        el.style.display = 'none';
        el.classList.remove('vb-lgn-error', 'vb-reg-success');
    }

    function setLoading(btn, on) {
        if (!btn) return;
        btn.disabled = on;
        btn.classList.toggle(LOADING, on);
    }

    /* ─── Обработчики страниц ───────────────────────────────── */

    document.addEventListener('DOMContentLoaded', () => {
        initRegister();
        initLogin();
        initConfirm();
        initForgot();
        initEyes();
        initProjectWarning();
    });

    /* Адрес проекта Supabase может быть недоступен — скажем об этом сразу,
     * а не сырым «Failed to fetch» после отправки формы. */
    function initProjectWarning() {
        const warn = () => {
            if (!window.VB_SupabaseUnreachable) return;
            const el = document.querySelector('.vb-conf-alert');
            if (el && !el.textContent) {
                showError(el, 'Сервер Supabase недоступен: проверьте адрес ' +
                    'проекта в supabaseClient.js (Supabase → Settings → API).');
            }
        };
        window.VB_onSupabaseUnreachable = warn;
        warn();   /* возможно, проверка доступности уже завершилась */
    }

    /* Глаз показа/скрытия пароля. */
    function initEyes() {
        document.querySelectorAll('.vb-lgn-eye').forEach((btn) => {
            const wrap = btn.parentElement;
            if (!wrap) return;
            const input = wrap.querySelector('input[type="password"]');
            const showIcon = btn.querySelector('.vb-lgn-eye__show');
            const hideIcon = btn.querySelector('.vb-lgn-eye__hide');
            if (!input) return;

            btn.addEventListener('click', () => {
                const showing = input.type === 'password';
                input.type = showing ? 'text' : 'password';
                if (showIcon) showIcon.style.display = showing ? 'none' : 'block';
                if (hideIcon) hideIcon.style.display = showing ? 'block' : 'none';
            });
        });
    }

    /* Регистрация. ID берём из разметки register.html:
       vb-reg-pass, vb-reg-agree, vb-register-btn, vb-register-alert.
       Раньше в коде стояли другие имена (vb-reg-password,
       vb-reg-terms, vb-register-submit, vb-reg-alert) — ни одного
       из них в разметке не было, из-за чего форма падала. */
    function initRegister() {
        const form = document.getElementById('vb-register-form');
        if (!form) return;

        const agree = document.getElementById('vb-reg-agree');
        const btn = document.getElementById('vb-register-btn');
        const alertEl = document.getElementById('vb-register-alert');

        /* Гейт согласия. Раньше условие вида
           «if (termsCheckbox && registerBtn)» оказывалось ложным
           (объекты не находились), и кнопка вообще не блокировалась:
           зарегистрироваться можно было, не приняв условия. */
        const sync = () => { if (btn && agree) btn.disabled = !agree.checked; };
        agree?.addEventListener('change', sync);
        sync();

        form.addEventListener('submit', async (e) => {
            e.preventDefault();
            if (agree && !agree.checked) {
                showError(alertEl, 'Примите условия использования');
                return;
            }
            clearError(alertEl);

            const name = document.getElementById('vb-reg-name')?.value.trim();
            const email = document.getElementById('vb-reg-email')?.value.trim();
            const pass = document.getElementById('vb-reg-pass')?.value;
            const again = document.getElementById('vb-reg-confirm')?.value;

            if (!name) return showError(alertEl, 'Введите имя');
            if (!email) return showError(alertEl, 'Введите email');
            if (!pass || pass.length < 6) {
                return showError(alertEl,
                    'Пароль должен быть не менее 6 символов');
            }
            if (pass !== again) {
                return showError(alertEl, 'Пароли не совпадают');
            }

            setLoading(btn, true);
            try {
                const res = await VB_Auth.register(name, email, pass);

                if (!res.ok) return showError(alertEl, res.error);
                if (res.needsConfirm) {
                    location.href = 'confirm.html?email=' +
                        encodeURIComponent(email);
                } else {
                    location.href = 'index.html';
                }
            } finally {
                /* Спиннер снимается всегда, даже если что-то упало. */
                setLoading(btn, false);
            }
        });
    }

    function initLogin() {
        const form = document.getElementById('vb-login-form');
        if (!form) return;

        const btn = form.querySelector('button[type="submit"]');
        const alertEl = document.getElementById('vb-login-alert');
        const recoverGroup = document.getElementById('vb-recover-pass-group');
        const recoverInput = document.getElementById('vb-recover-password');
        const passGroup = document.getElementById('vb-login-pass-group');
        const rememberRow = form.querySelector('.vb-lgn-row');
        const state = { recovery: VB_Auth.isRecoveryLink() };

        /* В режиме восстановления не редиректим и показываем
         * скрытое поле «Новый пароль». */
        const applyRecoveryUI = () => {
            const emailGroup = document.getElementById('vb-email')?.closest('.vb-lgn-group');
            if (emailGroup) emailGroup.style.display = 'none';
            if (passGroup) passGroup.style.display = 'none';
            if (rememberRow) rememberRow.style.display = 'none';
            if (recoverGroup) recoverGroup.style.display = '';
            if (btn) btn.querySelector('.vb-lgn-submit__label').textContent = 'Сохранить пароль';
            showError(alertEl, 'Придумайте новый пароль');
        };

        if (state.recovery) {
            applyRecoveryUI();
        } else {
            /* Уже вошедших сразу отправляем на главную. */
            VB_Auth.redirectIfAuthed();
            /* Если supabase-js уже очистил hash, событие
               PASSWORD_RECOVERY всё равно расскажет о ссылке из письма. */
            VB_Auth.onPasswordRecovery(() => {
                state.recovery = true;
                applyRecoveryUI();
            });
        }

        form.addEventListener('submit', async (e) => {
            e.preventDefault();
            clearError(alertEl);

            if (state.recovery) {
                /* Режим восстановления: сохраняем новый пароль */
                const pass = recoverInput?.value;
                if (!pass || pass.length < 6) {
                    return showError(alertEl, 'Пароль должен быть не менее 6 символов');
                }
                setLoading(btn, true);
                try {
                    const res = await VB_Auth.updatePassword(pass);
                    if (!res.ok) return showError(alertEl, res.error);
                    /* Успех — переходим на главную */
                    location.href = 'index.html';
                } finally {
                    setLoading(btn, false);
                }
                return;
            }

            /* Обычный вход */
            const email = document.getElementById('vb-email')?.value.trim();
            const pass = document.getElementById('vb-password')?.value;
            if (!email || !pass) {
                return showError(alertEl, 'Заполните все поля');
            }

            /* «Запомнить меня» влияет на то, где хранится сессия. */
            VB_Auth.setRemember(
                !!document.getElementById('vb-remember')?.checked);

            setLoading(btn, true);
            try {
                const res = await VB_Auth.login(email, pass);
                if (!res.ok) {
                    showError(alertEl, res.error);
                    /* Если email не подтверждён — предложить отправить код повторно */
                    if (/не подтверждена/i.test(res.error)) {
                        const resend = confirm(
                            'Почта не подтверждена. Отправить код подтверждения повторно?');
                        if (resend && email) {
                            const r = await VB_Auth.resendCode(email);
                            if (r.ok) showSuccess(alertEl, 'Код отправлен повторно');
                            else showError(alertEl, r.error);
                        }
                    }
                    return;
                }
                location.href = 'index.html';
            } finally {
                setLoading(btn, false);
            }
        });
    }

    /* Подтверждение шестизначного кода. */
    function initConfirm() {
        const form = document.getElementById('vb-confirm-form');
        if (!form) return;

        const cells = [...document.querySelectorAll('#vb-conf-cells .vb-conf-cell')];
        const alertEl = document.getElementById('vb-conf-alert');
        const emailEl = document.getElementById('vb-conf-email');
        const btn = form.querySelector('button[type="submit"]');
        const resend = document.getElementById('vb-resend');
        const timer = document.getElementById('vb-resend-timer');

        /* Ссылка из письма уже подтвердила почту — идём на главную.
         * requireAuth(false) — не редиректим на login, если сессии нет:
         * пользователь должен остаться и ввести код. */
        VB_Auth.requireAuth(false).then((user) => {
            if (user) location.href = 'index.html';
        });

        const email = new URLSearchParams(location.search).get('email')
            || window.__vbConfirmEmail || '';
        if (emailEl && email) emailEl.textContent = email;

        /* В письме Supabase может быть и ссылка, и 6 цифр — подскажем оба пути. */
        if (alertEl) {
            showSuccess(alertEl,
                'Откройте письмо: по ссылке подтверждение сработает само, ' +
                'а если там 6 цифр — введите их ниже.');
        }

        cells.forEach((cell, i) => {
            cell.addEventListener('input', () => {
                cell.value = cell.value.replace(/\D/g, '').slice(0, 1);
                /* Визуальная обратная связь: заполнена или нет */
                cell.classList.toggle('vb-conf-filled', !!cell.value);
                if (cell.value && i < cells.length - 1) {
                    cells[i + 1].focus();
                }
            });
            cell.addEventListener('keydown', (e) => {
                if (e.key === 'Backspace' && !cell.value && i > 0) {
                    cells[i - 1].focus();
                }
            });
            cell.addEventListener('paste', (e) => {
                e.preventDefault();
                const digits = (e.clipboardData.getData('text') || '')
                    .replace(/\D/g, '').slice(0, cells.length);
                digits.split('').forEach((d, k) => {
                    if (cells[k]) cells[k].value = d;
                });
                cells[Math.min(digits.length, cells.length - 1)].focus();
            });
        });

        form.addEventListener('submit', async (e) => {
            e.preventDefault();
            clearError(alertEl);

            const token = cells.map((c) => c.value).join('');
            if (token.length !== cells.length) {
                return showError(alertEl, 'Введите все шесть цифр');
            }
            if (!email) {
                return showError(alertEl,
                    'Не указан email — откройте страницу из письма');
            }

            setLoading(btn, true);
            try {
                const res = await VB_Auth.verifyCode(email, token);
                if (!res.ok) {
                    showError(alertEl, res.error);
                    /* Подсветка всех ячеек красным */
                    cells.forEach((c) => {
                        c.value = '';
                        c.classList.remove('vb-conf-filled');
                        c.classList.add('vb-conf-wrong');
                    });
                    cells[0]?.focus();
                    /* Убираем подсветку через 600 мс */
                    setTimeout(() => cells.forEach(c => c.classList.remove('vb-conf-wrong')), 600);
                    return;
                }
                location.href = 'index.html';
            } finally {
                setLoading(btn, false);
            }
        });

        /* Повторная отправка с обратным отсчётом. */
        if (resend && timer) {
            let left = 0;
            let ticking = null;

            const render = () => {
                if (left > 0) {
                    resend.disabled = true;
                    timer.textContent = ` (${left})`;
                } else {
                    resend.disabled = false;
                    timer.textContent = '';
                }
            };

            const start = () => {
                if (ticking) clearInterval(ticking);
                left = 60;
                render();
                ticking = setInterval(() => {
                    left -= 1;
                    render();
                    if (left <= 0) clearInterval(ticking);
                }, 1000);
            };
            start();

            resend.addEventListener('click', async () => {
                if (!email) {
                    return showError(alertEl, 'Не указан email');
                }
                resend.disabled = true;
                const res = await VB_Auth.resendCode(email);
                if (!res.ok) {
                    showError(alertEl, res.error);
                    resend.disabled = false;
                    return;
                }
                start();
            });
        }
    }

    /* Восстановление пароля. */
    function initForgot() {
        const form = document.getElementById('vb-forgot-form');
        if (!form) return;

        const alertEl = document.getElementById('vb-forgot-alert');
        const btn = form.querySelector('button[type="submit"]');

        form.addEventListener('submit', async (e) => {
            e.preventDefault();
            clearError(alertEl);

            const email = document.getElementById('vb-forgot-email')?.value.trim();
            if (!email) {
                return showError(alertEl, 'Введите email');
            }

            setLoading(btn, true);
            try {
                const res = await VB_Auth.resetPassword(email);
                if (!res.ok) return showError(alertEl, res.error);
                showSuccess(alertEl, res.message +
                    '. Если письма нет — проверьте «Спам»: Supabase ' +
                    'ограничивает частоту отправки, иногда нужно подождать.');
            } finally {
                setLoading(btn, false);
            }
        });
    }
})();
