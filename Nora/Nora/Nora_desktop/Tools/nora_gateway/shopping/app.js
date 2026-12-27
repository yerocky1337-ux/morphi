'use strict';
(() => {
  const $ = id => document.getElementById(id);
  const storage = localStorage;
  const root = 'nora-shopping:';
  const tg = window.Telegram?.WebApp;
  const read = (key, fallback) => {
    try { return JSON.parse(storage.getItem(root + key)) ?? fallback; } catch { return fallback; }
  };
  const write = (key, value) => storage.setItem(root + key, JSON.stringify(value));
  let session = read('session', null);
  const hinted = tg?.initDataUnsafe?.user?.id;
  if (hinted && String(hinted) !== session?.account) session = null;
  let snapshot = session ? read(session.account + ':lists', []) : [];
  let selected = null, working = false, editing = null, connection = false, problem = '';
  const message = {
    sign_in_required: 'Откройте покупки заново из чата с ботом.',
    list_unavailable: 'Список удалён или доступ к нему отозван.',
    invite_unavailable: 'Приглашение использовано или устарело.',
    item_unavailable: 'Товар удалён на другом устройстве.',
    owner_required: 'Это действие доступно владельцу списка.',
    shopping_unavailable: 'Сервер покупок временно недоступен.'
  };

  function node(tag, title) {
    const element = document.createElement(tag);
    if (title !== undefined) element.textContent = title;
    return element;
  }
  function button(title, callback) {
    const element = node('button', title);
    element.type = 'button';
    element.addEventListener('click', callback);
    return element;
  }
  const queuePrefix = () => root + session.account + ':op:';
  function queue() {
    if (!session) return [];
    const prefix = queuePrefix();
    return Object.keys(storage).filter(key => key.startsWith(prefix)).sort().map(key => {
      const value = read(key.slice(root.length), null);
      return value ? { key, value } : null;
    }).filter(Boolean);
  }
  function currentLists() { return projectShopping(snapshot, queue().map(entry => entry.value)); }
  function selectedList() { return currentLists().find(list => list.id === selected); }

  async function request(route, payload = {}, authorization = session ? 'Shopping ' + session.session : '') {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 12000);
    const response = await fetch('api/' + route, {
      method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: authorization },
      body: JSON.stringify(payload), signal: controller.signal
    }).finally(() => clearTimeout(timer));
    const result = await response.json();
    if (!response.ok) {
      const failure = new Error(message[result.error] || 'Не удалось выполнить действие.');
      failure.status = response.status;
      throw failure;
    }
    return result;
  }

  async function signIn() {
    if (!tg?.initData) return;
    try {
      const result = await request('session', {}, 'tma ' + tg.initData);
      if (session?.account !== result.account) {
        snapshot = read(result.account + ':lists', []);
        selected = null;
      }
      session = { account: result.account, session: result.session };
      write('session', session);
    } catch (error) {
      if (!session) problem = error.message;
    }
  }

  async function sync() {
    if (working || !session) return;
    working = true;
    try {
      let fresh = await request('state');
      snapshot = fresh.lists;
      let rejected = '';
      for (const entry of queue()) {
        try {
          const result = await request('mutate', entry.value);
          if (entry.value.action === 'join') selected = result.id;
          snapshot = projectShopping(snapshot, [entry.value]);
          write(session.account + ':lists', snapshot);
          storage.removeItem(entry.key);
        } catch (error) {
          if (![400, 403, 404, 409].includes(error.status)) throw error;
          rejected = error.message;
          storage.removeItem(entry.key);
        }
      }
      fresh = await request('state');
      snapshot = fresh.lists;
      write(session.account + ':lists', snapshot);
      connection = true;
      problem = rejected || problem;
    } catch (error) {
      connection = false;
      if (error.status === 401) problem = error.message;
    } finally {
      working = false;
      render();
    }
  }

  let lastTime = 0;
  function enqueue(change) {
    const op = crypto.randomUUID();
    try {
      lastTime = Math.max(lastTime + 1, Date.now());
      storage.setItem(queuePrefix() + String(lastTime).padStart(15, '0') + ':' + op, JSON.stringify({ ...change, op }));
    } catch {
      problem = 'Не удалось сохранить изменение на устройстве.';
      render();
      return false;
    }
    problem = '';
    render();
    void sync();
    return true;
  }

  function render() {
    const lists = currentLists();
    const pending = queue().length;
    $('workspace').hidden = !session;
    $('sign-in').hidden = !!session;
    $('status').textContent = problem || (session
      ? (pending ? `Ожидают отправки: ${pending}` : connection ? 'Синхронизировано' : 'Нет связи. Показаны сохранённые списки.')
      : 'Войдите через Telegram.');
    if (!session) return;
    if (!lists.some(list => list.id === selected)) selected = lists[0]?.id ?? null;
    const signature = JSON.stringify(lists) + selected;
    if (render.signature === signature) return;
    render.signature = signature;
    const focused = document.activeElement?.dataset.item;
    $('lists').replaceChildren(...lists.map(list => {
      const option = node('option', list.title);
      option.value = list.id;
      return option;
    }));
    $('lists').value = selected || '';
    const list = lists.find(value => value.id === selected);
    $('empty').hidden = !!list;
    $('active').hidden = !list;
    if (!list) return;
    $('title').textContent = list.title;
    $('manage').hidden = !list.owner;
    $('items').replaceChildren();
    const categories = new Map();
    for (const item of [...list.items].sort((a, b) => Number(a.done) - Number(b.done))) {
      const key = item.category || 'Без категории';
      if (!categories.has(key)) categories.set(key, []);
      categories.get(key).push(item);
    }
    for (const [category, items] of categories) {
      $('items').append(node('h3', category));
      for (const item of items) {
        const row = node('div');
        row.className = 'item';
        const checkbox = node('input');
        checkbox.type = 'checkbox';
        checkbox.dataset.item = item.id;
        checkbox.checked = item.done;
        checkbox.addEventListener('change', () => enqueue({ list: list.id, item: item.id, action: 'check', done: checkbox.checked }));
        const label = node('label');
        const title = node('span', item.name + (item.quantity ? ' · ' + item.quantity : ''));
        title.className = item.done ? 'done' : '';
        label.append(checkbox, title);
        const edit = button('Изменить', () => openForm('Изменить товар', itemFields(item), values => {
          const changes = Object.fromEntries(Object.entries(values).filter(([key, value]) => item[key] !== value));
          if (!Object.keys(changes).length) return true;
          return enqueue({ ...changes, list: list.id, item: item.id, action: 'edit' });
        }));
        edit.setAttribute('aria-label', 'Изменить «' + item.name + '»');
        const remove = button('Убрать', () => enqueue({ list: list.id, item: item.id, action: 'remove' }));
        remove.setAttribute('aria-label', 'Убрать «' + item.name + '»');
        row.append(label, edit, remove);
        $('items').append(row);
        if (focused === item.id) checkbox.focus({ preventScroll: true });
      }
    }
    if (!list.items.length) $('items').append(node('p', 'В списке пока нет товаров.'));
  }

  function itemFields(item) {
    return [['name', 'Товар', 120, item.name], ['quantity', 'Количество', 40, item.quantity],
      ['category', 'Категория', 60, item.category]];
  }
  function openForm(title, fields, action) {
    $('dialog-title').textContent = title;
    $('dialog-body').replaceChildren(...fields.map(([name, label, limit, value]) => {
      const container = node('label', label);
      const input = node('input');
      input.name = name;
      input.value = value || '';
      input.maxLength = limit;
      input.required = !['quantity', 'category'].includes(name);
      container.append(input);
      return container;
    }));
    editing = action;
    $('submit').hidden = false;
    $('submit').textContent = 'Сохранить';
    if (!$('dialog').open) $('dialog').showModal();
  }

  function manage(list) {
    $('dialog-title').textContent = 'Участники списка';
    $('dialog-body').replaceChildren();
    $('submit').hidden = true;
    const invite = button('Создать код приглашения', async () => {
      invite.disabled = true;
      try {
        const { invite: code } = await request('mutate', { list: list.id, action: 'invite', op: crypto.randomUUID() });
        const label = node('label', 'Передайте этот одноразовый код участнику.');
        const input = node('input');
        input.readOnly = true;
        input.value = code;
        label.append(input);
        $('dialog-body').append(label);
        input.focus();
        input.select();
      } catch (error) { problem = error.message; render(); }
      finally { invite.disabled = false; }
    });
    $('dialog-body').append(invite);
    for (const member of list.members) {
      const row = node('div', 'Telegram ID ' + member);
      row.className = 'toolbar';
      row.append(button('Отозвать доступ', async () => {
        try {
          await request('mutate', { list: list.id, member, action: 'revoke', op: crypto.randomUUID() });
          $('dialog').close();
          await sync();
        } catch (error) { problem = error.message; render(); }
      }));
      $('dialog-body').append(row);
    }
    $('dialog-body').append(button('Переименовать список', () => openForm('Переименовать список',
      [['title', 'Название', 80, list.title]], value => enqueue({ ...value, list: list.id, action: 'rename' }))));
    $('dialog-body').append(button('Удалить список', () => {
      openForm('Удалить общий список?', [], () => enqueue({ list: list.id, action: 'delete_list' }));
      $('dialog-body').append(node('p', 'Список и его товары будут удалены у всех участников.'));
      $('submit').textContent = 'Удалить';
    }));
    if (!$('dialog').open) $('dialog').showModal();
  }

  const values = form => Object.fromEntries([...new FormData(form)].map(([key, value]) => [key, value.trim()]));
  $('dialog-form').addEventListener('submit', async event => {
    event.preventDefault();
    const submit = $('submit');
    submit.disabled = true;
    try { if (await editing(values(event.currentTarget))) $('dialog').close(); }
    catch (error) { problem = error.message; render(); }
    finally { submit.disabled = false; }
  });
  $('cancel').onclick = () => $('dialog').close();
  $('lists').onchange = event => { selected = event.target.value; render(); };
  $('refresh').onclick = () => { problem = ''; void signIn().then(sync).then(render); };
  $('create').onclick = () => openForm('Новый список', [['title', 'Название', 80]], value => {
    selected = crypto.randomUUID();
    return enqueue({ ...value, list: selected, action: 'create' });
  });
  $('join').onclick = () => openForm('Принять приглашение', [['invite', 'Код приглашения', 64]],
    value => enqueue({ ...value, action: 'join' }));
  $('manage').onclick = () => { const list = selectedList(); if (list) manage(list); };
  $('add').onsubmit = event => {
    event.preventDefault();
    if (!selected) return;
    const form = event.currentTarget;
    if (enqueue({ ...values(form), list: selected, item: crypto.randomUUID(), action: 'add' })) form.reset();
  };
  window.addEventListener('online', sync);
  window.addEventListener('storage', event => {
    if (session && event.key?.startsWith(queuePrefix())) { render(); void sync(); }
  });
  document.addEventListener('visibilitychange', () => { if (!document.hidden) void sync(); });
  setInterval(() => { if (!document.hidden) void sync(); }, 8000);
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
  tg?.ready();
  render();
  void signIn().then(sync).then(render);
})();
