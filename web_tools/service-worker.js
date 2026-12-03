'use strict';

const cacheName = 'booth-scan-__BUILD_HASH__';
const assetPaths = __OFFLINE_ASSETS__;
const assets = assetPaths.map((path) => new URL(path, self.registration.scope).href);
const assetSet = new Set(assets);
const index = new URL('index.html', self.registration.scope).href;

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    try {
      await cache.addAll(assets.map((url) => new Request(url, { cache: 'reload' })));
    } catch (error) {
      await caches.delete(cacheName);
      throw error;
    }
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith('booth-scan-') && key !== cacheName) {
        await caches.delete(key);
      }
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  url.search = '';
  const appNavigation = request.mode === 'navigate' &&
    (url.href === self.registration.scope || url.href === index);
  if (!appNavigation && !assetSet.has(url.href)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    return (await cache.match(appNavigation ? index : url.href)) ?? fetch(request);
  })());
});
