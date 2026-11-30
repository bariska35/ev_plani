const CACHE = 'ev-plani-shell-v1'
const SHELL = ['/', '/manifest.webmanifest', '/icons/icon-192.png', '/icons/icon-512.png']
self.addEventListener('install', event => { event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(SHELL))); self.skipWaiting() })
self.addEventListener('activate', event => { event.waitUntil(Promise.all([self.clients.claim(), caches.keys().then(keys => Promise.all(keys.filter(key => key !== CACHE).map(key => caches.delete(key))))])) })
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET' || new URL(event.request.url).origin !== self.location.origin) return
  event.respondWith(fetch(event.request).then(response => { if (response.ok) caches.open(CACHE).then(cache => cache.put(event.request, response.clone())); return response }).catch(() => caches.match(event.request).then(cached => cached || caches.match('/'))))
})
self.addEventListener('push', event => {
  let message = { title: 'Ev Planı', body: 'Planlarda bir güncelleme var.', url: '/' }
  try { if (event.data) message = { ...message, ...event.data.json() } } catch { if (event.data) message.body = event.data.text() }
  event.waitUntil(self.registration.showNotification(message.title, { body: message.body, icon: '/icons/icon-192.png', badge: '/icons/icon-192.png', tag: message.tag || 'ev-plani', data: { url: message.url || '/' }, renotify: true }))
})
self.addEventListener('notificationclick', event => { event.notification.close(); event.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => { const target = new URL(event.notification.data?.url || '/', self.location.origin).href; const existing = list.find(client => client.url.startsWith(self.location.origin)); return existing ? existing.focus().then(client => client.navigate(target)) : self.clients.openWindow(target) })) })
