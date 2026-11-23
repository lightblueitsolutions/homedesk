/* HomeDesk page script for push notifications (Phase 1 section 11.4).
 *
 * A HomeDesk push carries no content (DL-133). When one arrives, this script asks HomeDesk, with
 * the person's own sign-in, for their newest unread notification and shows it. Tapping it opens
 * HomeDesk at the record. Nothing else is cached or stored here. */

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
