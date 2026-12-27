/* Service worker Mini Nora.
 *
 * Задача узкая: дать интерфейс мгновенно, когда сеть пропала, — то
 * есть на сцене, где wi-fi отваливается, страница не белеет.
 *
 * Чего он НЕ делает намеренно:
 *  — не кэширует /api/*. Там живая память, и показать устаревшие
 *    факты хуже, чем честно показать ошибку;
 *  — не кэширует поток /api/stream, иначе напоминания застынут;
 *  — не трогает запросы с токеном: чужой кэш мог бы отдать их мимо
 *    проверки доступа.
 *
 * Работает только на localhost или по HTTPS: браузер не регистрирует
 * service worker на http://192.168.x.x, и это правильно — иначе
 * защищённый интерфейс был бы доступен постороннему из сети.
 */

const CACHE = "mini-nora-v1";

/* Оболочка: всё, что нужно, чтобы интерфейс открылся офлайн. */
const SHELL = [
  "/",
  "/static/style.css",
  "/static/app.js",
  "/static/icon.svg",
  "/static/manifest.json",
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE)
      /* addAll падает целиком, если хоть один файл не загрузился.
         Кэшируем по одному: одна недоступная иконка не должна
         срывать установку всего приложения. */
      .then((cache) => Promise.allSettled(
        SHELL.map((url) => cache.add(url))
      ))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))
      ))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (event) => {
  const { request } = event;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  /* Данные и поток — только из сети. */
  if (url.pathname.startsWith("/api/")) return;

  /* Страница и стили: сначала сеть, при неудаче — кэш.
     Так обновления доезжают сразу, но интерфейс открывается и без сети. */
  event.respondWith(
    fetch(request)
      .then((response) => {
        if (response.ok) {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put(request, copy));
        }
        return response;
      })
      .catch(() => caches.match(request)
        .then((cached) => cached || caches.match("/")))
  );
});

/* Просьба страницы обновить содержимое: новая версия вступает в силу
   после перезагрузки, а не молча посреди разговора. */
self.addEventListener("message", (event) => {
  if (event.data === "skip-waiting") self.skipWaiting();
});
