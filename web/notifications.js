"use strict";

// This preference belongs to this browser, independent of the host's Apple account.
const notificationKey = "obweb-notifications";
const notificationBox = $("notifications"), previewBox = $("notification-previews");
const canNotify = "Notification" in window && "serviceWorker" in navigator &&
  "ServiceWorkerRegistration" in window && "showNotification" in ServiceWorkerRegistration.prototype;
function notificationMode() {
  return canNotify && Notification.permission === "granted" ? localStorage.getItem(notificationKey) : null;
}
function notificationSettings(note) {
  const mode = notificationMode();
  notificationBox.checked = !!mode;
  notificationBox.disabled = !canNotify;
  $("preview-setting").hidden = $("test-notification").hidden = !mode;
  previewBox.checked = mode === "preview";
  $("notification-help").textContent = note || (!canNotify
    ? "Notifications aren’t available in this browser."
    : Notification.permission === "denied"
    ? "Allow notifications in this site’s browser settings, then try again."
    : "Alerts appear when this inbox is in the background. Keep a signed-in tab open.");
}

let notificationWorker;
async function worker() {
  if (!notificationWorker) {
    await navigator.serviceWorker.register("/sw.js");
    notificationWorker = (await navigator.serviceWorker.ready).active;
  }
  return notificationWorker;
}
function dismissAlerts() {
  notificationWorker?.postMessage({type:"clear"});
}
function restartAlerts() {
  notificationSettings();
  if (session && !$("inbox").hidden) {
    stopWatching();
    startWatching();
  }
}
notificationBox.onchange = async () => {
  const current = session;
  if (!notificationBox.checked) {
    localStorage.removeItem(notificationKey);
    dismissAlerts();
    restartAlerts();
    return;
  }
  notificationBox.disabled = true;
  try {
    const permission = await Notification.requestPermission();
    if (permission !== "granted") return notificationSettings(
      permission === "default" ? "Permission dismissed. Turn on notifications to try again." : "");
    await worker();
    if (session !== current) return notificationSettings();
    localStorage.setItem(notificationKey, "private");
    restartAlerts();
  } catch {
    notificationSettings("Couldn’t enable notifications. Check site permissions and try again.");
  }
};
$("test-notification").onclick = async () => {
  const current = session;
  try {
    const registration = await navigator.serviceWorker.ready;
    if (!notificationMode() || session !== current) return;
    await registration.showNotification("OpenBubbles", {
      body:"Test notification from this browser.", tag:"obweb-test", data:{type:"open-inbox"}
    });
  } catch {
    notificationSettings("Couldn’t send a test notification. Check your browser permissions.");
  }
};
previewBox.onchange = () => {
  if (!notificationMode()) return notificationSettings();
  localStorage.setItem(notificationKey, previewBox.checked ? "preview" : "private");
  dismissAlerts();
  restartAlerts();
};
window.addEventListener("storage", event => {
  if (event.key === notificationKey) restartAlerts();
});

async function sendAlerts(next, current) {
  const mode = notificationMode();
  if (!mode) return;
  const incoming = next.call?.phase === "incoming";
  const ended = current.ringing && !incoming;
  const ring = incoming && current.ringing !== next.call.id;
  current.ringing = incoming ? next.call.id : null;
  if (!next.alerts?.length && !ring && !ended) return;
  const target = await worker();
  if (session !== current || mode !== notificationMode()) return;
  if (ended) target.postMessage({type:"end-call"});
  if (ring) target.postMessage({type:"call", id:next.call.id,
    title:mode === "preview" ? next.call.name : null});
  for (const alert of next.alerts || []) {
    target.postMessage({type:"message", id:alert.id,
      title:mode === "preview" ? alert.title : null,
      body:mode === "preview" ? alert.body : null});
  }
}

async function openAlert(id) {
  if (!session || $("inbox").hidden || !Number.isSafeInteger(id)) return;
  const current = session;
  try {
    const chat = await request("api/alert-chat?id=" + id);
    if (current !== session) return;
    for (const dialog of document.querySelectorAll("dialog[open]")) dialog.close();
    select(chat);
  } catch (error) {
    if (session === current) status(error.message);
  }
}
if (canNotify) navigator.serviceWorker.addEventListener("message", ({data}) => {
  if (data?.type === "open-message") openAlert(data.id);
  if (data?.type === "open-call" && currentCall && !callSheet.open) callSheet.showModal();
});
function restoreAlerts() {
  if (notificationMode()) worker().catch(() => notificationSettings("Couldn’t start notifications."));
  const match = location.hash.match(/^#alert=(\d+)$/);
  if (match) {
    history.replaceState(null, "", location.pathname);
    openAlert(Number(match[1]));
    return true;
  }
}
