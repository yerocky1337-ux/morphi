'use strict';
const cacheName = 'nora-shopping-v1';
const assets = ['.', 'app.js', 'state.js', 'app.css'].map(path => new URL(path, self.registration.scope).href);
self.addEventListener('install', event => event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(assets))));
self.addEventListener('activate', event => event.waitUntil(caches.keys().then(keys => Promise.all(keys
  .filter(key => key.startsWith('nora-shopping-') && key !== cacheName).map(key => caches.delete(key))))));
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET') return;
  const url = new URL(event.request.url);
  url.search = '';
  if (!assets.includes(url.href)) return;
  event.respondWith(fetch(event.request).catch(async () =>
    (await caches.open(cacheName)).match(url.href)));
});
