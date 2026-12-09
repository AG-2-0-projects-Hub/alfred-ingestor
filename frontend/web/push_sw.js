// Phone alerts (web push). Registered at scope /push/ only: it controls no page,
// caches nothing and never touches Flutter's own service worker.

self.addEventListener('push', (event) => {
  // Every push must show something, even if the payload is empty or broken.
  let p = {};
  try { p = event.data.json() || {}; } catch (_) {}
  event.waitUntil(self.registration.showNotification(p.title || 'A guest needs you', {
    body: p.body || '',
    tag: p.tag || 'guest-alert', // same guest again replaces, never stacks
    renotify: true,              // ...and still buzzes
    icon: '/icons/Icon-192.png',
    badge: '/icons/badge-96.png',
    data: { url: p.url || '/' },
  }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = new URL(event.notification.data?.url || '/', self.location.origin).href;
  const page = (u) => u.split('#')[0]; // Flutter may add "#/" to the address
  // Focus a tab already on that page, else open it. (WindowClient.navigate only
  // works on pages this worker controls, which by design is none.)
  event.waitUntil(
    clients.matchAll({ type: 'window', includeUncontrolled: true })
      .then((tabs) => tabs.find((t) => page(t.url) === page(url))?.focus() ?? clients.openWindow(url)),
  );
});
