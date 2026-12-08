const prefix = 'beautybox-web-trial-v1-';
const cacheName = prefix + '__BUILD_VERSION__';
const scope = new URL(self.registration.scope);
const home = new URL('index.html', scope).href;
const live = new URL('live.html', scope).href;
const livePath = new URL(live).pathname;
const files = new Set(__PRECACHE_ASSETS__.map((file) => new URL(file, scope).href));

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    await cache.addAll([...files].map((url) => new Request(url, { cache: 'reload' })));
  })());
});

self.addEventListener('message', (event) => {
  if (event.data === 'activate-web-update' && event.source?.url === new URL('update.html', scope).href) {
    event.waitUntil(self.skipWaiting());
  } else if (event.data === 'activate-web-release:__BUILD_VERSION__' && event.source?.url
    && new URL(event.source.url).pathname === livePath) {
    event.waitUntil(self.skipWaiting());
  }
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter((key) => key.startsWith(prefix) && key !== cacheName)
      .map((key) => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  const key = url.pathname === scope.pathname ? home : url.origin + url.pathname;
  if (request.mode === 'navigate' && (key === home || key === live)) {
    event.respondWith((async () => {
      try {
        const response = await fetch(live, { cache: 'no-store' });
        if (response.ok) return response;
      } catch {
        // A cached HTML file always points to assets of the same release.
      }
      const cache = await caches.open(cacheName);
      return (await cache.match(live)) || Response.error();
    })());
    return;
  }
  if (!files.has(key)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    return (await cache.match(key)) || fetch(request);
  })());
});
