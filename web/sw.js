"use strict";

// Only the signed-in page receives messages. No request interception or caching.
const windows = () => self.clients.matchAll({type:"window", includeUncontrolled:true});
const recent = new Set();
let pending = Promise.resolve();
self.addEventListener("message", event => {
  // Serialize notifications across tabs, including the focused-window check.
  pending = pending.catch(() => {}).then(async () => {
    const {type, id, title, body} = event.data;
    const call = type === "call";
    if (type === "clear" || type === "end-call") {
      const alerts = await self.registration.getNotifications();
      for (const alert of alerts) {
        if (type === "clear" || alert.tag === "obweb-call") alert.close();
      }
      return;
    }
    if (!call && (type !== "message" || !Number.isSafeInteger(id))) return;
    const key = type + "-" + id;
    if (recent.has(key)) return;
    recent.add(key);
    if (recent.size > 200) recent.delete(recent.values().next().value);
    if ((await windows()).some(client => client.focused && client.visibilityState === "visible")) return;
    await self.registration.showNotification(title || "OpenBubbles", {
      body:call ? "Incoming FaceTime call" : body || "New message",
      tag:call ? "obweb-call" : "obweb-" + id,
      data:call ? {type:"open-call"} : {type:"open-message", id}
    });
  });
  event.waitUntil(pending);
});
self.addEventListener("notificationclick", event => {
  const data = event.notification.data;
  event.notification.close();
  event.waitUntil((async () => {
    const [client] = await windows();
    if (client) {
      await client.focus();
      client.postMessage(data);
    } else {
      await self.clients.openWindow(Number.isSafeInteger(data.id) ? "/#alert=" + data.id : "/");
    }
  })());
});
