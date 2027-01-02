/* HomeDesk page script for push notifications (Phase 1 section 11.4).
 *
 * A HomeDesk push carries no content (DL-133). When one arrives, this script asks HomeDesk, with
 * the person's own sign-in, for their newest unread notification and shows it. Tapping it opens
 * HomeDesk at the record.
 *
 * Offline mode (Phase 3 section 15, DL-1575): when a field person's company has it on, the field
 * screen asks this script to keep ONE page, /offline, and the files it needs. That page holds no
 * data (the phone fills it from its own store). When a field page cannot load because there is no
 * connection, /offline is shown instead. Nothing else is ever kept: every other request goes to
 * the network exactly as before. Signing out removes the kept page. */

const SHELL = "homedesk-offline-shell";
// The app's own versioned files (scripts, styles, fonts) seen while offline mode is on, so the
// offline screen's later-loaded parts open too. They hold no data.
const STATIC = "homedesk-offline-static";

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  event.waitUntil(
    (async () => {
      let note = { title: "HomeDesk", body: "You have a new notification.", link: "/", id: "homedesk" };
      try {
        const res = await fetch("/api/notifications/latest", { credentials: "same-origin", cache: "no-store" });
        if (res.ok) note = { ...note, ...(await res.json()) };
      } catch {
        // Offline or signed out: the plain line above is shown.
      }
      const link = typeof note.link === "string" && /^\/(?!\/)/.test(note.link) ? note.link : "/";
      await self.registration.showNotification(note.title, {
        body: note.body,
        tag: String(note.id || "homedesk"),
        icon: "/brand/homedesk-mark.svg",
        badge: "/brand/homedesk-mark.svg",
        data: { link },
      });
    })(),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const link = (event.notification.data && event.notification.data.link) || "/";
  event.waitUntil(
    (async () => {
      const all = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
      for (const c of all) {
        if ("focus" in c) {
          await c.focus();
          if ("navigate" in c) await c.navigate(link);
          return;
        }
      }
      await self.clients.openWindow(link);
    })(),
  );
});

// ---------------------------------------------------------------------------------------------
// Offline mode
// ---------------------------------------------------------------------------------------------

/** Keeps /offline and the scripts, styles and fonts it loads (all from this site). */
async function warmShell() {
  const res = await fetch("/offline", { credentials: "same-origin", cache: "no-store" });
  if (!res.ok) return;
  const html = await res.clone().text();
  const urls = new Set();
  // Script and style tags, and the chunks the page names in its inline data (loaded later).
  for (const m of html.matchAll(/\/_next\/static\/[A-Za-z0-9_\-.~/]+/g)) urls.add(m[0].replace(/\\$/, ""));
  const files = [];
  for (const url of urls) {
    const r = await fetch(url, { credentials: "same-origin" });
    if (!r.ok) continue;
    files.push([url, r]);
    if (url.endsWith(".css")) {
      const css = await r.clone().text();
      for (const f of css.matchAll(/url\((\/_next\/static\/media\/[^)]+)\)/g)) {
        const fr = await fetch(f[1], { credentials: "same-origin" });
        if (fr.ok) files.push([f[1], fr]);
      }
    }
  }
  // Fetch everything first, so a lost connection half-way keeps the old copy. Then the new files
  // go in, the page after them, and only then the old files go: at no moment is there no page.
  const cache = await caches.open(SHELL);
  for (const [url, r] of files) await cache.put(url, r);
  await cache.put("/offline", res);
  const now = new Set(["/offline", ...files.map(([url]) => url)]);
  for (const k of await cache.keys()) if (!now.has(new URL(k.url, self.location.origin).pathname)) await cache.delete(k);
}
// One at a time, so that one round never takes away what the next one has just kept.
let warming = Promise.resolve();

self.addEventListener("message", (event) => {
  if (event.origin && event.origin !== self.location.origin) return;
  const type = event.data && event.data.type;
  if (type === "homedesk-offline-warm") event.waitUntil((warming = warming.then(warmShell).catch(() => undefined)));
  if (type === "homedesk-offline-drop")
    event.waitUntil(Promise.all([caches.delete(SHELL), caches.delete(STATIC)]));
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;
  // A field page with no connection: the kept offline screen, if the company has offline mode on.
  if (req.mode === "navigate" && (url.pathname === "/field" || url.pathname.startsWith("/field/") || url.pathname === "/offline")) {
    event.respondWith(
      fetch(req).catch(async () => {
        const kept = await caches.match("/offline", { cacheName: SHELL });
        return kept || Response.error();
      }),
    );
    return;
  }
  // The app's own files: from the network (kept while offline mode is on), or the kept copy when
  // there is no connection.
  if (url.pathname.startsWith("/_next/static/") || url.pathname.startsWith("/fonts/")) {
    event.respondWith(
      fetch(req)
        .then(async (res) => {
          if (res.ok && (await caches.has(SHELL))) {
            const copy = res.clone();
            const cache = await caches.open(STATIC);
            await cache.put(url.pathname, copy);
            const keys = await cache.keys();
            // Never grows without end: the oldest go first.
            for (const k of keys.slice(0, Math.max(0, keys.length - 400))) await cache.delete(k);
          }
          return res;
        })
        .catch(async () => {
          const kept = (await caches.match(url.pathname, { cacheName: SHELL })) || (await caches.match(url.pathname, { cacheName: STATIC }));
          return kept || Response.error();
        }),
    );
  }
});
