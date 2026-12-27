/* Smoke-тест auth.js без браузера: мок DOM + мок клиента Supabase.
 * Проверяет реальные обработчики форм из js/js/auth.js. */
ObjC.import('Foundation');

var AUTH_REL = '/web_nora/js/js/auth.js';

/* Ищем корень проекта вверх от текущего каталога, чтобы тест
   не зависел от того, откуда его запустили. */
function findAuth() {
    var fm = $.NSFileManager.defaultManager;
    var dir = ObjC.unwrap(fm.currentDirectoryPath);
    for (var i = 0; i < 8; i++) {
        var cand = ObjC.unwrap(
            fm.fileExistsAtPathIsDirectory(dir + AUTH_REL, null) ? dir + AUTH_REL : '');
        if (cand) return cand;
        var up = dir.substring(0, dir.lastIndexOf('/'));
        if (up === dir || !up) break;
        dir = up;
    }
    throw new Error('Не найден ' + AUTH_REL + ' выше ' +
        ObjC.unwrap(fm.currentDirectoryPath));
}

var AUTH = findAuth();

/* JXA не знает URLSearchParams и таймеры */
if (typeof globalThis.URLSearchParams === 'undefined') {
    globalThis.URLSearchParams = function (qs) {
        this._d = {};
        var s = String(qs || '').replace(/^\?/, '');
        if (s) s.split('&').forEach(function (kv) {
            var i = kv.indexOf('=');
            var k = i < 0 ? kv : kv.slice(0, i);
            var v = i < 0 ? '' : kv.slice(i + 1);
            try {
                this._d[decodeURIComponent(k.replace(/\+/g, ' '))] =
                    decodeURIComponent(v.replace(/\+/g, ' '));
            } catch (e) {}
        }, this);
    };
    globalThis.URLSearchParams.prototype.get = function (k) {
        return this._d[k] === undefined ? null : this._d[k];
    };
}
/* JXA не знает URL — нужен для pageUrl('index.html') в auth.js. */
if (typeof globalThis.URL === 'undefined') {
    globalThis.URL = function (name, base) {
        if (base === undefined) { this.href = String(name); return; }
        var b = String(base);
        var i = b.lastIndexOf('/');
        this.href = (i >= 0 ? b.slice(0, i + 1) : b) + String(name);
    };
}
if (typeof globalThis.setInterval === 'undefined') {
    globalThis.setInterval = function () { return 0; };
    globalThis.clearInterval = function () {};
}
if (typeof globalThis.setTimeout === 'undefined') {
    globalThis.setTimeout = function () { return 0; };
    globalThis.clearTimeout = function () {};
}

/* ---------- мок DOM: только элементы текущей страницы ---------- */
function El(id) {
    this.id = id; this.value = ''; this.checked = false;
    this.textContent = ''; this.disabled = false; this.style = {};
    this._cls = {};
    var self = this;
    this.classList = {
        add: function (c) { self._cls[c] = true; },
        remove: function (c) { delete self._cls[c]; },
        toggle: function (c, on) {
            if (on === undefined) on = !self._cls[c];
            if (on) self._cls[c] = true; else delete self._cls[c];
        },
        contains: function (c) { return !!self._cls[c]; }
    };
    this._l = {};
}
El.prototype.addEventListener = function (ev, fn) {
    (this._l[ev] = this._l[ev] || []).push(fn);
};
/* В реальном DOM значение обработчика не возвращается, но здесь
   это удобный способ дождаться async-обработчика. */
El.prototype.fire = function (ev) {
    var ls = this._l[ev] || [], last;
    for (var i = 0; i < ls.length; i++) last = ls[i]({ preventDefault: function () {} });
    return last;
};

El.prototype.querySelector = function (sel) {
    if (!this._q) this._q = new El(sel);
    return this._q;
};
El.prototype.querySelectorAll = function () { return []; };

var els = {};
var docL = {};
globalThis.document = {
    getElementById: function (id) { return els[id] || null; },
    querySelector: function () { return null; },
    querySelectorAll: function () { return []; },
    addEventListener: function (ev, fn) { docL[ev] = fn; }
};

globalThis.window = globalThis;
globalThis.localStorage = {
    _d: {},
    getItem: function (k) { return this._d[k] === undefined ? null : this._d[k]; },
    setItem: function (k, v) { this._d[k] = String(v); },
    removeItem: function (k) { delete this._d[k]; }
};

var href = '';
globalThis.location = {
    get href() { return href; },
    set href(v) { href = v; },
    protocol: 'http:',
    hostname: 'project.supabase.co',
    search: '',
    hash: ''
};

/* ---------- мок клиента Supabase ---------- */
var calls = [], FAIL = {}, SESSION = null;
function ok(d) { return Promise.resolve({ data: d || {}, error: null }); }
function bad(m) { return Promise.resolve({ data: {}, error: { message: m } }); }

globalThis.supabase = { auth: {
    getSession: function () {
        return SESSION ? ok({ session: { user: { id: 'u1' } } }) : ok({ session: null });
    },
    signInWithPassword: function (c) {
        calls.push(['signInWithPassword', c]);
        return FAIL.login ? bad(FAIL.login)
            : ok({ user: { id: 'u1' }, session: { user: { id: 'u1' } } });
    },
    signUp: function (c) {
        calls.push(['signUp', c]);
        if (FAIL.hangSignUp) return new Promise(function () {});
        if (FAIL.throwSignUp) return Promise.reject(new Error('fetch failed'));
        if (FAIL.signUp) return bad(FAIL.signUp);
        return ok(FAIL.withSession
            ? { user: { id: 'u1' }, session: { user: { id: 'u1' } } }
            : { user: { id: 'u1' }, session: null });
    },
    signOut: function () { calls.push(['signOut', null]); return ok(); },
    verifyOtp: function (c) { calls.push(['verifyOtp', c]); return ok({ user: { id: 'u1' } }); },
    resend: function (c) { calls.push(['resend', c]); return ok(); },
    resetPasswordForEmail: function (c) { calls.push(['reset', c]); return ok(); }
} };

/* ---------- загрузка auth.js ---------- */
var src = ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(AUTH, $.NSUTF8StringEncoding, null));
(0, eval)(src);

/* ---------- отчёт ---------- */
var pass = 0, bad_ = 0;
function check(name, cond, extra) {
    if (cond) { pass++; console.log('  ✓ ' + name); }
    else { bad_++; console.log('  ★ ПРОВАЛ: ' + name + (extra ? '  → ' + extra : '')); }
}
/* Вызывает ли клиент метод m. Возвращает {ok, arg}, потому что
   аргумент у signOut равен null и сам по себе не показателен. */
function findCall(m) {
    for (var i = 0; i < calls.length; i++) {
        if (calls[i][0] === m) return { ok: true, arg: calls[i][1] };
    }
    return { ok: false, arg: undefined };
}
/* fields: {id: value}.  Угадывает форму по наличию vb-*-form. */
function boot(fields) {
    els = {};
    calls = []; FAIL = {}; href = ''; SESSION = null;
    var formId = null;
    for (var k in fields) {
        els[k] = new El(k);
        els[k].value = fields[k];
        if (/form$/.test(k)) formId = k;
    }
    docL['DOMContentLoaded']();
    return els[formId];
}

/* Несколько микрозадач подряд: даёт асинхронному коду время
   завершиться, пока прокачивается runloop. */
function tick(n) {
    var p = Promise.resolve();
    for (var i = 0; i < (n || 10); i++) p = p.then(function () {});
    return p;
}

/* ---------- тесты ---------- */
var chain = Promise.resolve();

chain = chain.then(function () {
    var form = boot({
        'vb-login-form': '', 'vb-login-alert': '',
        'vb-email': '  user@example.com  ', 'vb-password': 'secret123'
    });
    return form.fire('submit').then(function () {
        var c = findCall('signInWithPassword');
        console.log('вход с верными данными');
        check('вызван signInWithPassword', c.ok);
        check('email обрезан от пробелов', c.ok && c.arg.email === 'user@example.com', JSON.stringify(c.arg));
        check('пароль передан как есть', c.ok && c.arg.password === 'secret123');
        check('редирект на index.html', href === 'index.html', href);
        check('ошибок не показано', !els['vb-login-alert'].textContent);
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-login-form': '', 'vb-login-alert': '',
        'vb-email': 'user@example.com', 'vb-password': 'wrong'
    });
    FAIL.login = 'Invalid login credentials';
    return form.fire('submit').then(function () {
        console.log('вход с неверным паролем');
        check('клиент вызван', findCall('signInWithPassword').ok);
        check('редиректа нет', href === '', href);
        check('показана ошибка', !!els['vb-login-alert'].textContent,
            JSON.stringify(els['vb-login-alert'].textContent));
    });
});

chain = chain.then(function () {
    var form = boot({ 'vb-login-form': '', 'vb-login-alert': '', 'vb-email': '', 'vb-password': '' });
    return form.fire('submit').then(function () {
        console.log('вход с пустыми полями');
        check('клиент НЕ вызван', !findCall('signInWithPassword').ok);
        check('показана ошибка', !!els['vb-login-alert'].textContent);
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = false;
    return form.fire('submit').then(function () {
        console.log('регистрация без согласия');
        check('клиент НЕ вызван', !findCall('signUp').ok);
        check('кнопка заблокирована', els['vb-register-btn'].disabled === true);
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret124',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    return form.fire('submit').then(function () {
        console.log('регистрация: пароли не совпадают');
        check('клиент НЕ вызван', !findCall('signUp').ok);
        check('сообщение о несовпадении',
            /не совпадают/i.test(els['vb-register-alert'].textContent),
            JSON.stringify(els['vb-register-alert'].textContent));
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': '123', 'vb-reg-confirm': '123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    return form.fire('submit').then(function () {
        console.log('регистрация: короткий пароль');
        check('клиент НЕ вызван', !findCall('signUp').ok);
        check('сообщение о длине', /6 символов/i.test(els['vb-register-alert'].textContent),
            JSON.stringify(els['vb-register-alert'].textContent));
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': '  Иван  ', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    return form.fire('submit').then(function () {
        var c = findCall('signUp');
        console.log('регистрация: нужно подтверждение почты');
        check('вызван signUp', c.ok);
        var o = c.arg && c.arg.options;
        check('имя обрезано и входит в metadata',
            !!(o && o.data && o.data.name === 'Иван'),
            JSON.stringify(c.arg));
        check('редирект на confirm.html с email',
            href === 'confirm.html?email=i%40example.com', href);
    });
});

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    FAIL.withSession = true;
    return form.fire('submit').then(function () {
        console.log('регистрация: сессия выдана сразу');
        check('редирект сразу на index.html', href === 'index.html', href);
    });
});

chain = chain.then(function () {
    console.log('выход');
    return globalThis.VB_Auth.logout().then(function () {
        check('вызван signOut', findCall('signOut').ok);
        check('редирект на login.html', href === 'login.html', href);
    });
});

chain = chain.then(function () {
    FAIL.login = 'Invalid login credentials';
    return globalThis.VB_Auth.login('u@example.com', 'x').then(function (r) {
        console.log('перевод ошибок Supabase');
        check('ошибка стала понятной', /неверн/i.test(r.error || ''), JSON.stringify(r.error));
    });
});

chain = chain.then(function () {
    console.log('уже вошедший открывает страницу входа');
    els = {}; calls = []; FAIL = {}; href = ''; SESSION = true;
    els['vb-login-form'] = new El('vb-login-form');
    els['vb-login-alert'] = new El('vb-login-alert');
    docL['DOMContentLoaded']();
    return tick(25).then(function () {
        check('редирект на index.html', href === 'index.html', href);
    });
});

/* ---------- прогон ----------
 *
 * Промисы в JXA не выполняются, пока не отдадим управление
 * runloop, поэтому итог считаем внутри обработчика и туда же
 * пишем файл результата: синхронный хвост скрипта выполняется
 * раньше промисов и sees пустые счётчики.
 *
 * Код возврата osascript не позволяет сделать надёжно, поэтому
 * его выставляет run_web_auth.sh по файлу результата.
 */
var RESULT = ObjC.unwrap($.NSProcessInfo.processInfo.environment
    .objectForKey('NORA_AUTH_RESULT')) || '/tmp/nora_auth_result.txt';

function saveResult(p, b, timedOut) {
    $.NSString.stringWithString(
        'pass=' + p + ' bad=' + b + ' timeout=' + (timedOut ? 1 : 0) + '\n'
    ).writeToFileAtomicallyEncodingError(RESULT, true, $.NSUTF8StringEncoding, null);
}

chain = chain.then(function () {
    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    FAIL.throwSignUp = true;
    return form.fire('submit').then(function () {
        console.log('регистрация: сеть отвалилась (fetch бросил исключение)');
        var btn = els['vb-register-btn'];
        check('ошибка показана', !!els['vb-register-alert'].textContent,
            JSON.stringify(els['vb-register-alert'].textContent));
        check('спиннер снят', !btn.classList.contains('vb-lgn-loading'));
        check('кнопка разблокирована', btn.disabled === false);
        check('редиректа нет', href === '', href);
    });
});

chain = chain.then(function () {
    /* Таймаут: временно подменяем setTimeout, чтобы он срабатывал
       сразу — реальных таймеров в JXA нет. */
    var realSetTimeout = globalThis.setTimeout;
    globalThis.setTimeout = function (fn) { Promise.resolve().then(fn); return 0; };

    var form = boot({
        'vb-register-form': '', 'vb-register-alert': '', 'vb-register-btn': '',
        'vb-reg-name': 'Иван', 'vb-reg-email': 'i@example.com',
        'vb-reg-pass': 'secret123', 'vb-reg-confirm': 'secret123',
        'vb-reg-agree': ''
    });
    els['vb-reg-agree'].checked = true;
    FAIL.hangSignUp = true;

    return form.fire('submit').then(function () {
        globalThis.setTimeout = realSetTimeout;
        console.log('регистрация: сервер не отвечает');
        var btn = els['vb-register-btn'];
        check('ошибка про таймаут показана',
            /не ответил/i.test(els['vb-register-alert'].textContent),
            JSON.stringify(els['vb-register-alert'].textContent));
        check('спиннер снят', !btn.classList.contains('vb-lgn-loading'));
        check('кнопка разблокирована', btn.disabled === false);
    });
});

var finished = false;
chain.then(function () {
    console.log('\n  Итог: ' + pass + ' ок, ' + bad_ + ' провалов');
    finished = true;
    saveResult(pass, bad_, false);
}, function (e) {
    console.log('  ★ ИСКЛЮЧЕНИЕ: ' + e);
    finished = true;
    saveResult(pass, bad_ + 1, false);
});

var deadline = Date.now() + 20000;
while (!finished && Date.now() < deadline) {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.02));
}

/* Синхронный хвост выполняется до промисов, поэтому итог здесь
   ещё пустой. Это нормально: если тесты отработают, обработчик
   выше перезапишет файл корректным результатом. Значит файл с
   timeout=1 останется только при настоящем зависании. */
if (pass + bad_ === 0) {
    saveResult(0, 1, true);
}