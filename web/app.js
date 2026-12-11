"use strict";

const $ = id => document.getElementById(id);
const pageSize = 50;
let session, active, chats = [], messageOffset = 0, generation = 0;
let chatOffset = 0, renderedHistory = "";
let historyVersion = 0, listVersion = 0, statusTimer;
const drafts = new Map(), sending = new Set();
let settingsTimer, syncRequest = false;
const replyTargets = new Map();
const dates = new Intl.DateTimeFormat(undefined, {month: "short", day: "numeric", hour: "numeric", minute: "2-digit"});

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}
function status(message) {
  clearTimeout(statusTimer);
  $("status").textContent = message;
  $("status").hidden = !message;
  if (message) statusTimer = setTimeout(() => { $("status").hidden = true; }, 8000);
}
function disconnect(reason = "") {
  generation++;
  session = active = null;
  chats = [];
  chatOffset = messageOffset = 0;
  renderedHistory = "";
  resetFeatures();resetCall();clearTimeout(typingEnd);typingChat=null;receiptSeen.clear();$("typing-status").hidden=true;
  releaseMedia();
  clearPortraits();
  stopWatching();
  replyTargets.clear();
  clearInterval(settingsTimer);
  for (const id of ["settings","details","file-sheet"]) $(id).close();
  $("passcode").value = $("account-handles").textContent = $("detail-name").textContent = $("reply-preview").textContent = "";
  $("members").replaceChildren();
  $("device").replaceChildren();
  delete $("device").dataset.options;
  $("sync-status").textContent = $("address").value = "";
  $("thread-avatar").replaceChildren();
  $("history").hidden = $("reply-bar").hidden = $("info").hidden = $("thread-avatar").hidden = true;
  $("thread-empty").hidden = false;
  drafts.clear();
  sending.clear();
  $("inbox").hidden = true;
  $("inbox").classList.remove("open");
  $("pair").hidden = false;
  $("setup-form").hidden = true;
  $("hardware-help").hidden = true;
  $("setup-fields").replaceChildren();
  $("pair-form").hidden = false;
  $("step-title").textContent = "OpenBubbles";
  $("step-help").textContent = "Unlock your private messaging server.";
  $("recipient").close();
  $("composer").hidden = $("more-messages").hidden = $("latest").hidden = true;
  $("search").value = $("draft").value = $("key").value = "";
  $("chats").replaceChildren();
  $("messages").replaceChildren();
  $("title").textContent = "Choose a conversation";
  $("pair-error").textContent = reason;
  status("");
  $("key").focus();
}

async function request(path, options = {}) {
  const current = session;
  const result = await fetch(path, {
    ...options, redirect: "error", cache: "no-store",
    headers: {Authorization: "Bearer " + current.key, ...(options.body && {"Content-Type": "application/json"})},
  });
  if (session !== current) throw new Error("Session closed.");
  if (!result.headers.get("Content-Type")?.includes("application/json"))
    throw new Error("Open the inbox from your running OpenBubbles host.");
  const body = await result.json();
  if (!result.ok) {
    if ([401, 403].includes(result.status)) disconnect(body.error);
    throw new Error(body.error || "Host request failed.");
  }
  return body;
}

function renderChats() {
  const filter = $("search").value.trim().toLowerCase();
  const pins = element("div", "pinned-chats");
  pins.setAttribute("role","group");
  pins.setAttribute("aria-label","Pinned conversations");
  const buttons = chats.filter(chat => (chat.name+" "+(chat.preview||"")+" "+(chat.memberNames||[]).join(" ")).toLowerCase().includes(filter)).map(chat => {
    const button = element("button", "chat");
    button.setAttribute("aria-current", String(active?.id === chat.id));
    const avatar = element("span", "avatar");
    fillAvatar(avatar,chat);
    avatar.setAttribute("aria-hidden", "true");
    const summary = element("span", "summary");
    const top = element("span", "summary-top");
    top.append(element("span","chat-name",chat.name));
    if (chat.time) top.append(element("time","list-time",listDate(chat.time)));
    summary.append(top);
    if (chat.preview) summary.append(element("span", "preview", chat.preview));
    button.append(avatar, summary);
    if (chat.unread) {
      const dot = element("span", "unread");
      dot.setAttribute("role", "img");
      dot.setAttribute("aria-label", "Unread");
      button.append(dot);
    }
    button.onclick = () => select(chat);
    if (chat.pinned && !filter) {
      button.classList.add("pinned");
      button.title = chat.name;
      button.setAttribute("aria-label", chat.name + (chat.unread ? ", unread" : ""));
      pins.append(button);
      if(chat.members?.length===1 && !/[+@0-9]/.test(chat.name))top.querySelector(".chat-name").textContent=chat.name.split(/\s+/)[0];
      button.draggable=true;
      button.ondragstart=e=>e.dataTransfer.setData("application/x-obweb-pin",chat.id);
      button.ondragover=e=>{if(e.dataTransfer.types.includes("application/x-obweb-pin"))e.preventDefault();};
      button.ondrop=e=>{const source=e.dataTransfer.getData("application/x-obweb-pin");if(source){e.preventDefault();movePin(source,chat.id);}};
      button.onkeydown=e=>{
        if(!e.altKey || !["ArrowLeft","ArrowRight"].includes(e.key))return;
        const pins=chats.filter(c=>c.pinned),index=pins.indexOf(chat);
        const sibling=pins[index+(e.key==="ArrowLeft"?-1:1)];if(!sibling)return;
        e.preventDefault();movePin(...(e.key==="ArrowLeft"?[chat.id,sibling.id]:[sibling.id,chat.id]),chat.id);
      };
    }
    button.dataset.chat = chat.id;
    if (editingPins) {
      const wrap=element("div","pin-row"), action=element("button","row-pin",chat.pinned?"−":"+");
      action.setAttribute("aria-label", (chat.pinned?"Unpin ":"Pin ")+chat.name);
      action.onclick=()=>togglePin(chat,action);
      if (button.classList.contains("pinned")) {
        wrap.classList.add("pinned");pins.append(wrap);
        const pinned=chats.filter(c=>c.pinned), index=pinned.indexOf(chat);
        const previous=pinned[index-1],next=pinned[index+1];
        for(const [label,neighbor,source,before] of [
          ["earlier",previous,chat.id,previous?.id],["later",next,next?.id,chat.id]
        ]){
          if(!neighbor)continue;
          const move=element("button","pin-move "+label,label==="earlier"?"‹":"›");
          move.setAttribute("aria-label","Move "+chat.name+" "+label);move.onclick=()=>movePin(source,before,chat.id);
          wrap.append(move);
        }
      }
      wrap.append(button,action);
      return wrap;
    }
    button.oncontextmenu = event => {event.preventDefault();editPins(true);};
    return button;
  });
  const regular = buttons.filter(button => !button.classList.contains("pinned"));
  $("chats").replaceChildren(...(pins.childElementCount ? [pins, ...regular] : regular));
  if (!buttons.length) $("chats").append(element("p", filter ? "empty no-match" : "empty", filter ? "No matching conversations." : "No conversations yet."));
  $("chats").dataset.count = buttons.length > 6 ? "full" : buttons.length ? "short" : "empty";
}

async function movePin(chat,before,focus) {
  if(chat===before)return;
  try {
    await request("api/move-pin?"+new URLSearchParams({chat}),{method:"POST",body:JSON.stringify({before})});
    await loadChats();
    if(focus)$("chats").querySelector('[data-chat="'+CSS.escape(focus)+'"]')?.focus();
  } catch(e){status(e.message);}
}
async function loadChats(offset = 0) {
  const current = session, version = ++listVersion;
  const rows = await request("api/chats?offset=" + offset);
  if (session !== current || version !== listVersion) return;
  const changed = JSON.stringify(chats) !== JSON.stringify(rows);
  const refreshed = changed && active && rows.find(chat => chat.id === active.id);
  if (refreshed) {
    Object.assign(active, refreshed);showTyping();
    $("title").textContent = active.name;
    fillAvatar($("thread-avatar"), active);
    if ($("details").open) renderMembers();
  }
  chats = rows;
  chatOffset = offset;
  $("recent-chats").hidden = !offset;
  $("more-chats").hidden = rows.length < pageSize;
  if (changed || !$("chats").childElementCount) renderChats();
}

function renderMessages(rows) {
  const ordered = rows.slice().reverse(), items = [];
  const lastOutbound = rows.find(row => row.mine);
  ordered.forEach((row,index) => {
    const prev=ordered[index-1], next=ordered[index+1];
    const boundary=!prev || Math.abs(row.time-prev.time)>3600000 || new Date(row.time).toDateString()!==new Date(prev.time).toDateString();
    if (boundary && row.time) items.push(dateDivider(row.time));
    const li = element("li", row.mine ? "mine" : "");
    const joined=!row.parent && prev && !boundary && prev.mine===row.mine && prev.sender===row.sender && row.time-prev.time<120000;
    const last=!next || next.parent || next.mine!==row.mine || next.sender!==row.sender || next.time-row.time>=120000;
    li.classList.toggle("joined",Boolean(joined));
    li.classList.toggle("last",last);
    if (!row.mine && !joined && (active?.members?.length>1)) li.append(element("span","sender",clean(row.display_sender || row.sender)));
    if (row.parent) {
      const quote=element("blockquote","quote");
      const quoted=element("button","quoted-message");
      quoted.type="button";
      quoted.append(element("span","quote-label",row.quote_mine === 1 ? "Reply to you" : row.quote_sender ? "Reply to "+clean(row.quote_sender) : "Reply to"),element("span","quote-text",row.quote || "Earlier message"));
      quoted.title="Show original message";
      quoted.onclick=()=>showOriginal(row.parent);
      li.classList.add("with-quote",row.quote_mine===1?"quote-outgoing":"quote-incoming");
      quote.append(quoted);
      if (row.threadCount) {
        const count=element("button","quote-count",row.threadCount+(row.threadCount===1?" Reply":" Replies"));
        count.onclick=()=>openThread(row);quote.append(count);
      }
      li.append(quote);
    }
    li.dataset.messageId=row.id || "";
    const line=element("div","bubble-line");
    const fileOnly = row.files?.length && (row.text === "Attachment" || row.text === row.files[0].name);
    const bubble=element("div",fileOnly ? "bubble file-only" : "bubble",fileOnly ? "" : row.text);
    bubble.title=row.time ? dates.format(row.time) : "";
    line.append(bubble);
    if(row.id && !row.withdrawn){
      const reply=element("button","reply-action","↶");
      reply.title="Reply to message";
      reply.setAttribute("aria-label","Reply to message");
      reply.onclick=()=>{replyTargets.set(active.id,row);renderReply();$("draft").focus();};
      line.append(reply);
    }
    li.append(line);
    for (const file of row.files || []) bubble.append(attachmentElement(file));
    const labels={failed:"Not sent",sending:"Sending…",unconfirmed:"Unconfirmed",sent:"Sent",delivered:"Delivered",read:"Read"};
    if (row.mine && (row === lastOutbound || row.failed)) li.append(element("p","meta",labels[row.status] || ""));
    decorateMessage(row,li,bubble);
    items.push(li);
  });
  releaseMedia(new Set(rows.flatMap(row => (row.files || []).map(file => file.record))));
  $("messages").replaceChildren(...items);
  if (!items.length) $("messages").append(element("li", "empty", "No messages on this page."));
}

// Keep touch transcripts uncluttered. Tap a bubble for its action or swipe right to reply.
let swipe;
const transcript = $("messages");
transcript.addEventListener("pointerdown", event => {
  const line = event.target.closest(".bubble-line");
  swipe = event.isPrimary && event.pointerType === "touch" && line && !event.target.closest("button")
    ? {line, x:event.clientX, y:event.clientY, id:event.pointerId} : null;
});
transcript.addEventListener("pointercancel", () => { swipe = null; });
transcript.addEventListener("pointerup", event => {
  const start = swipe;
  swipe = null;
  if (!start || start.id !== event.pointerId || !start.line.isConnected) return;
  const dx = event.clientX - start.x, dy = Math.abs(event.clientY - start.y);
  for (const line of transcript.querySelectorAll(".actions-open")) {
    if (line !== start.line) line.classList.remove("actions-open");
  }
  if (dx > 48 && dy < 26) {
    start.line.classList.remove("actions-open");
    start.line.querySelector(".reply-action")?.click();
  } else if (Math.abs(dx) < 9 && dy < 9 && !window.getSelection()?.toString()) {
    start.line.classList.toggle("actions-open");
  }
});

async function loadHistory(offset = messageOffset, jump = false) {
  if (!active) return;
  const chat = active, current = session, version = ++historyVersion;
  const rows = await request("api/messages?" + new URLSearchParams({chat: chat.id, offset}));
  if (session !== current || active !== chat || version !== historyVersion) return;
  const pane = $("history");
  const atBottom = pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 40;
  messageOffset = offset;
  $("latest").hidden = !offset;
  $("more-messages").hidden = rows.length < pageSize;
  const snapshot = JSON.stringify(rows);
  if (renderedHistory !== snapshot) {
    renderMessages(rows);
    renderedHistory = snapshot;
  }
  if (jump || atBottom) pane.scrollTop = offset && jump ? 0 : pane.scrollHeight;
  if(session.readReceipts && !offset && !document.hidden && (atBottom||jump) && chat.members?.length===1){
    const recent=rows.find(r=>!r.mine);
    if(recent && receiptSeen.get(chat.id)!==recent.id){
      receiptSeen.set(chat.id,recent.id);
      sendSignal(chat,{action:"read",id:recent.id}).catch(()=>{if(session===current)receiptSeen.delete(chat.id);});
    }
  }
}

function select(chat) {
  if (active?.id !== chat.id) {releaseMedia();stopEffects();}
  if(active?.id!==chat.id)stopTyping();
  active = chat;showTyping();
  showDraftEffect();
  renderedHistory = "";
  messageOffset = 0;
  $("title").textContent = chat.name;
  $("video-call").hidden=$("info").hidden=$("thread-avatar").hidden=$("history").hidden=false;
  $("thread-empty").hidden=true;
  fillAvatar($("thread-avatar"),chat);
  renderReply();
  $("draft").value = drafts.get(chat.id) || "";
  $("send").disabled = sending.has(chat.id);
  $("composer").hidden = false;
  if (!attachMenu.hidden) setAttachMenu(false);
  updateComposer();
  $("inbox").classList.add("open");
  $("messages").replaceChildren();
  $("latest").hidden = $("more-messages").hidden = true;
  renderChats();
  loadHistory(0, true).catch(error => { if (active === chat) status(error.message); });
}

const steps = {
  hardware: ["Set up iMessage", "Enter a code from Mac Hardware Info to activate this server.", [["hardware", "Hardware code", "text"]]],
  account: ["Apple Account", "Sign in to iMessage through your private server.", [["account", "Email or phone number", "text"], ["password", "Password", "password"]]],
  verify: ["Verification code", "Enter the code Apple sent to your trusted device or phone.", [["code", "Six-digit code", "text"]]],
  phone: ["Trusted number", "Choose where Apple should send your verification code.", []],
  restore: ["Reconnect", "Reconnect this server to your saved Apple registration.", []],
};
let stage;
async function showStep(state) {
  stage = state.stage;
  if (stage === "ready") {
    session.readReceipts=!!state.readReceipts;session.handles=state.handles || [];updateCall(state.call);
    const current = session;
    await loadChats();
    if (session !== current) return;
    $("pair").hidden = true;
    $("inbox").hidden = false;
    startWatching();
    $("setup-fields").replaceChildren();
    $("mode").textContent = "";
    if (chats.length && !matchMedia("(max-width:650px)").matches) select(chats[0]);
    else $("new-chat").focus();
    return;
  }
  const [title, help, fields] = steps[stage];
  $("step-title").textContent = title;
  $("step-help").textContent = state.notice || help;
  $("pair-form").hidden = true;
  $("setup-form").hidden = false;
  $("hardware-help").hidden = stage !== "hardware";
  $("sms").hidden = !state.canUseSms;
  $("restart").hidden = !["verify","phone"].includes(stage);
  const container = $("setup-fields");
  container.replaceChildren();
  for (const [name, label, type] of fields) {
    const caption = element("label", "", label);
    const input = document.createElement("input");
    caption.htmlFor = input.id = "setup-" + name;
    Object.assign(input, {name, type, required: true, spellcheck:false});
    input.autocomplete = {account:"username",password:"current-password",code:"one-time-code"}[name] || "off";
    if (name === "code") { input.inputMode = "numeric"; input.maxLength = 6; }
    container.append(caption, input);
  }
  if (stage === "phone") {
    const pick = document.createElement("select");
    pick.name = "phone";
    pick.setAttribute("aria-label", "Trusted number");
    for (const phone of state.phones) pick.add(new Option(phone.name,phone.id));
    container.append(pick);
  }
  (container.querySelector("input,select") || $("continue")).focus();
}
$("pair-form").onsubmit = async event => {
  event.preventDefault();
  if (!window.isSecureContext || location.protocol === "file:") {
    $("pair-error").textContent = "Open this server over HTTPS or localhost."; return;
  }
  const attempt = ++generation;
  session = {key:$("key").value.trim()};
  $("key").value = $("pair-error").textContent = "";
  try {
    const state = await request("api/session");
    if (generation === attempt) await showStep(state);
  } catch (error) { if (generation === attempt) disconnect(error.message); }
};
$("setup-form").onsubmit = async event => {
  event.preventDefault();
  if ($("continue").disabled) return;
  const data = Object.fromEntries(new FormData(event.currentTarget));
  if (event.submitter?.value) data.action = event.submitter.value;
  if (stage === "phone") data.phone = Number(data.phone);
  $("pair-error").textContent = "";
  $("continue").disabled = true;
  $("continue").textContent = "Connecting…";
  try {
    const result = await request("api/setup", {method:"POST",body:JSON.stringify({stage,...data})});
    await showStep(result);
  } catch (error) {
    if (session) {
      const current = await request("api/session").catch(() => null);
      if (current && current.stage !== stage) await showStep(current);
    }
    $("pair-error").textContent = error.message;
  } finally {
    $("continue").disabled = false;
    $("continue").textContent = "Continue";
  }
};
$("new-chat").onclick = () => {
  $("address-error").textContent = "";
  $("recipient").showModal();
  $("address").focus();
};
let contactTimer, chosenRecipients=[];
function renderRecipients() {
  $("recipients").replaceChildren(...chosenRecipients.map(address=>{
    const b=element("button","recipient-chip",address+" ×");b.type="button";
    b.setAttribute("aria-label","Remove "+address);b.onclick=()=>{chosenRecipients=chosenRecipients.filter(s=>s!==address);renderRecipients();};return b;
  }));
  $("address").required=!chosenRecipients.length;
}
$("add-recipient").onclick=()=>{
  const value=$("address").value.trim();
  if(!value)return;
  if(!chosenRecipients.includes(value))chosenRecipients.push(value);
  renderRecipients();$("address").value="";$("address").focus();
};
$("address").oninput = () => {
  clearTimeout(contactTimer);
  const term = $("address").value.trim();
  $("contact-choices").replaceChildren();
  if (!term) return;
  contactTimer = setTimeout(async () => {
    try {
      const rows = await request("api/contacts?" + new URLSearchParams({q:term}));
      if ($("recipient").open && $("address").value.trim() === term) {
        $("contact-choices").replaceChildren(...rows.map(row => new Option(row.name, clean(row.address))));
      }
    } catch (error) { if ($("recipient").open) status(error.message); }
  }, 120);
};
$("recipient").addEventListener("close", () => {
  clearTimeout(contactTimer);chosenRecipients=[];renderRecipients();$("address").value="";
  $("contact-choices").replaceChildren();
});
$("cancel").onclick = () => $("recipient").close();
$("recipient-form").onsubmit = async event => {
  event.preventDefault();
  const button = event.submitter;
  button.disabled = true;
  try {
    const recipients=[...new Set([...chosenRecipients,$("address").value.trim()].filter(Boolean))];
    const chat=await request("api/chats",{method:"POST",body:JSON.stringify(recipients.length===1?{address:recipients[0]}:{recipients})});
    $("recipient").close();
    $("address").value = "";
    select(chat);
    await loadChats();
    $("draft").focus();
  } catch (error) { $("address-error").textContent = error.message; }
  finally { button.disabled = false; }
};
$("draft").onkeydown = event => {
  if (event.key === "Enter" && !event.shiftKey && !event.isComposing && matchMedia("(pointer:fine)").matches) {
    event.preventDefault();
    $("composer").requestSubmit();
  }
};
$("disconnect").onclick = () => disconnect();
$("search").oninput = renderChats;
$("back").onclick = () => { $("inbox").classList.remove("open"); $("search").focus(); };
$("recent-chats").onclick = () => loadChats(0).catch(error => status(error.message));
$("more-chats").onclick = () => loadChats(chatOffset + pageSize).catch(error => status(error.message));
$("more-messages").onclick = () => loadHistory(messageOffset + pageSize, true).catch(error => status(error.message));
$("latest").onclick = () => loadHistory(0, true).catch(error => status(error.message));
let typingChat=null, typingEnd, typingRefresh=0;
const receiptSeen=new Map();
function showTyping(){
  const names=active?.typing || [], chat=active;
  $("typing-status").hidden=!names.length;
  $("typing-status").textContent=names.length?names.map(s=>chat.memberNames?.[chat.members?.indexOf(s)] || clean(s)).join(", ")+(names.length===1?" is typing…":" are typing…"):"";
}
function sendSignal(chat,data){
  return request("api/signal?"+new URLSearchParams({chat:chat.id}),{method:"POST",body:JSON.stringify(data)});
}
function stopTyping(){
  clearTimeout(typingEnd);
  if(typingChat && session)sendSignal(typingChat,{action:"typing",on:false}).catch(()=>{});
  typingChat=null;
}
function typeInChat(){
  if(!active || !$("draft").value.trim()){stopTyping();return;}
  const now=Date.now();
  if(typingChat!==active || now-typingRefresh>5000){
    typingChat=active;typingRefresh=now;
    sendSignal(active,{action:"typing",on:true}).catch(()=>{});
  }
  clearTimeout(typingEnd);typingEnd=setTimeout(stopTyping,3500);
}
function updateComposer(){
  $("mic").hidden=!!$("draft").value.trim();
  $("send").hidden=!$("draft").value.trim();
  $("send").disabled=!$("draft").value.trim() || sending.has(active?.id);
  $("draft").rows=Math.min(5,Math.max(1,$("draft").value.split("\n").length));
}
$("draft").oninput = () => { if (active) drafts.set(active.id, $("draft").value);typeInChat();updateComposer(); };
$("composer").onsubmit = async event => {
  event.preventDefault();
  const chat = active, current = session, text = $("draft").value;
  if (!chat || !text.trim() || sending.has(chat.id)) return;
  const parent = replyTargets.get(chat.id)?.id;
  const effect=draftEffects.get(chat.id);
  stopTyping();sending.add(chat.id);
  $("send").disabled = true;
  try {
    await request("api/messages?" + new URLSearchParams({chat: chat.id}), {method: "POST", body: JSON.stringify({text,parent,effect})});
    if (session !== current) return;
    status("");
    if(draftEffects.get(chat.id)===effect) draftEffects.delete(chat.id);
    showDraftEffect();
    if(replyTargets.get(chat.id)?.id === parent) replyTargets.delete(chat.id);
    if (active===chat) renderReply();
    if (drafts.get(chat.id) === text) {
      drafts.delete(chat.id);
      if (active === chat) $("draft").value = "";
    }

  } catch (error) {
    if (session === current) status(error.message + " Check the conversation before retrying.");
    return;
  } finally {
    if (session === current) {
      sending.delete(chat.id);
      if (active === chat) updateComposer();
    }
  }
  if (active === chat) loadHistory(0, true).catch(error => status(error.message));
};

// Keep one authenticated wait open. SQLite commits wake it immediately.
let watchController;
function stopWatching() {
  watchController?.abort();
  watchController = null;
}
async function startWatching() {
  if (!session || $("inbox").hidden || document.hidden || watchController) return;
  const current = session, controller = new AbortController();
  watchController = controller;
  let revision;
  while (watchController === controller && session === current) {
    try {
      const next = await request("api/changes" + (revision == null ? "" : "?since=" + revision), {signal:controller.signal});
      if (watchController !== controller) break;
      if (!Number.isSafeInteger(next.revision)) throw Error("Invalid update.");
      if ("call" in next)updateCall(next.call);
      if (next.revision === revision) continue;
      const reads = [];
      if (chatOffset === 0) reads.push(loadChats());
      if (active && messageOffset === 0 && (!matchMedia("(max-width:650px)").matches || $("inbox").classList.contains("open"))) reads.push(loadHistory());
      await Promise.all(reads);
      revision = next.revision;
      if (watchController === controller) $("mode").textContent = "";
    } catch {
      if (watchController !== controller) break;
      $("mode").textContent = "Reconnecting…";
      await new Promise(resolve => setTimeout(resolve, 1800));
    }
  }
}
document.addEventListener("visibilitychange", () => { if (document.hidden) stopWatching(); else startWatching(); });

const picker = $("file-picker");
let fileTarget;
// Compose menu: a real menu button whose items open the file picker with a type filter.
const attachMenu = $("attach-menu"), attachItems = [...attachMenu.querySelectorAll("[role=menuitem]")];
function setAttachMenu(open, focus = 0) {
  attachMenu.hidden = !open;
  $("attach").setAttribute("aria-expanded", String(open));
  if (open) attachItems.at(focus)?.focus();
}
$("attach").onclick = () => setAttachMenu(attachMenu.hidden);
$("attach").onkeydown = event => {
  if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
  event.preventDefault();
  setAttachMenu(true, event.key === "ArrowUp" ? -1 : 0);
};
attachMenu.onkeydown = event => {
  const index = attachItems.indexOf(document.activeElement), count = attachItems.length;
  const move = {ArrowDown: index + 1, ArrowUp: index - 1, Home: 0, End: count - 1}[event.key];
  if (move != null) { event.preventDefault(); attachItems[(move + count) % count].focus(); }
  else if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); setAttachMenu(false); $("attach").focus(); }
  else if (event.key === "Tab") { $("attach").focus(); setAttachMenu(false); }
};
attachItems.forEach(item => item.onclick = () => {
  setAttachMenu(false);
  $("attach").focus();
  runComposeAction(item.dataset.action);
});
attachMenu.parentElement.addEventListener("focusout", event => {
  if (!attachMenu.hidden && !attachMenu.parentElement.contains(event.relatedTarget)) setAttachMenu(false);
});
document.addEventListener("pointerdown", event => {
  if (!attachMenu.hidden && !event.target.closest(".attach-wrap")) setAttachMenu(false);
});
picker.onchange = () => {
  const file = picker.files[0];
  if (!file || !active) return;
  if (file.size > 50 * 1024 * 1024) { status("Maximum file size is 50 MB."); return; }
  queueFile(file,picker.dataset.kind || null);
};
function queueFile(file,kind){
  if(!active)return;
  fileTarget = {chat: active, parent: replyTargets.get(active.id)?.id, effect:draftEffects.get(active.id), kind, file};
  $("file-description").textContent = file.name + " · " + active.name;
  $("file-error").textContent = "";
  $("file-sheet").showModal();
}
$("file-form").onsubmit = async event => {
  event.preventDefault();
  const target = fileTarget, current = session;
  if (!target || $("file-send").disabled) return;
  const {chat, parent, file} = target;
  const query = new URLSearchParams({chat: chat.id, name: file.name});
  if (parent) query.set("parent", parent);
  if(target.effect)query.set("effect",target.effect);
  if(target.kind)query.set("kind",target.kind);
  $("file-send").disabled = true;
  $("file-send").textContent = "Sending…";
  try {
    const res = await fetch("api/files?" + query, {method:"POST", redirect:"error", cache:"no-store", headers:{
      Authorization:"Bearer " + current.key, "Content-Type":file.type || "application/octet-stream"
    }, body:file});
    const body = await res.json();
    if (current !== session) return;
    if (!res.ok) throw Error(body.error || "File could not be sent.");
    if (replyTargets.get(chat.id)?.id === parent) replyTargets.delete(chat.id);
    if(draftEffects.get(chat.id)===target.effect)draftEffects.delete(chat.id);
    showDraftEffect();
    if (fileTarget === target) $("file-sheet").close();
    if (active === chat) { renderReply(); await loadHistory(0, true); }
  } catch (error) {
    if (current === session) {
      const message = error.message + " Check the conversation before retrying.";
      if ($("file-sheet").open) $("file-error").textContent = message; else status(message);
    }
  } finally {
    $("file-send").disabled = false;
    $("file-send").textContent = "Send";
  }
};
$("file-sheet").onclose = () => { fileTarget = null; picker.value = ""; $("file-description").textContent = ""; };

function clean(address) { return (address || "").replace(/^(tel:|mailto:)/,""); }
const portraits = new Map();
function clearPortraits() {
  for (const entry of portraits.values()) if(entry.url)URL.revokeObjectURL(entry.url);
  portraits.clear();
}
function applyPortrait(node,hash) {
  node.dataset.photo=hash || "";
  if(!hash)return;
  const current=session;
  let entry=portraits.get(hash);
  if(!entry) {
    entry={};portraits.set(hash,entry);
    entry.promise=fetch("api/portrait?"+new URLSearchParams({id:hash}),{headers:{Authorization:"Bearer "+current.key},cache:"no-store",redirect:"error"})
      .then(async res=>{
        if(!res.ok)throw Error();
        const blob=await res.blob();
        if(session!==current || portraits.get(hash)!==entry)return;
        entry.url=URL.createObjectURL(blob);
        return entry.url;
      }).catch(()=>{if(portraits.get(hash)===entry)portraits.delete(hash);});
  }
  entry.promise.then(url=>{
    if(!url || !node.isConnected || session!==current || node.dataset.photo!==hash)return;
    const img=new Image();img.alt="";img.src=url;node.replaceChildren(img);
  });
}
function fillAvatar(node,chat){
  node.dataset.photo="";
  const name=clean(chat.name).trim(), words=name.split(/\s+/);
  node.textContent=(words.length>1?words[0][0]+words.at(-1)[0]:name[0] || "•").toUpperCase();
  const hue=Array.from(name).reduce((n,c)=>(n+c.codePointAt(0))%6,0);
  node.className="avatar tint-"+hue;
  if (/^[+0-9(]/.test(name)) { node.textContent=""; node.classList.add("silhouette"); }
  if (chat.members?.length>1) {
    node.textContent="";
    node.className="avatar group-avatar";
    const names=chat.memberNames || chat.members;
    for(let i=0;i<Math.min(names.length,3);i++){
      const name=clean(names[i]);
      const tile=element("span","mini-avatar");
      if(/^[+0-9]/.test(name))tile.classList.add("silhouette");
      else tile.textContent=name.replace(/@.*/,"").split(/[ ._-]+/).slice(0,2).map(s=>s[0]).join("").toUpperCase();
      node.append(tile);applyPortrait(tile,chat.photos?.[i]);
    }
  } else applyPortrait(node,chat.photos?.[0]);
}
function listDate(t){
  const date=new Date(t),today=new Date();
  return date.toDateString()===today.toDateString()?date.toLocaleTimeString([], {hour:"numeric",minute:"2-digit"}):date.toLocaleDateString([],{month:"short",day:"numeric"});
}
function dateDivider(t){
  const d=new Date(t),now=new Date(),li=element("li","date-divider");
  const day=d.toDateString()===now.toDateString()?"Today":d.toLocaleDateString([],{weekday:"short",month:"short",day:"numeric",...(d.getFullYear()!==now.getFullYear()&&{year:"numeric"})});
  li.append(element("strong","",day)," "+d.toLocaleTimeString([],{hour:"numeric",minute:"2-digit"}));
  return li;
}
function renderReply(){
  const row=replyTargets.get(active?.id);
  $("reply-bar").hidden=!row;
  $("reply-preview").textContent=effectFor(row?.effect)?.name==="Invisible Ink" && !revealedInk.has(row.id) ? "Invisible ink" : row?.text || "";
}
$("clear-reply").onclick=()=>{if(active)replyTargets.delete(active.id);renderReply();$("draft").focus();};
$("empty-compose").onclick=()=>$("new-chat").click();
function renderMembers(){
  $("pin-chat").textContent = active.pinned ? "Unpin conversation" : "Pin conversation";
  $("pin-chat").setAttribute("aria-pressed", String(!!active.pinned));
  const members=active.members || [active.id];
  $("detail-name").textContent=active.name;
  fillAvatar($("detail-avatar"),active);
  $("members-title").textContent=members.length>1 ? members.length+" people" : "iMessage address";
  $("members").replaceChildren(...members.map((m,i)=>{
    const name=active.memberNames?.[i] || clean(m);
    const item=element("li","member"), avatar=element("span"), text=element("span","member-text");
    avatar.setAttribute("aria-hidden","true");
    fillAvatar(avatar,{name});
    text.append(element("strong","",name));
    if(active.memberNames?.[i] && active.memberNames[i]!==clean(m))text.append(element("span","member-handle",clean(m)));
    if (members.length === 1) {
      item.classList.add("direct-address");
      item.textContent = clean(m);
    } else item.append(avatar,text);
    return item;
  }));
}
$("pin-chat").onclick = () => togglePin(active,$("pin-chat"));
async function togglePin(chat,pin) {
  if (!chat || pin.disabled) return;
  pin.disabled = true;
  try {
    const result = await request("api/pin?" + new URLSearchParams({chat:chat.id}), {method:"POST",body:JSON.stringify({pinned:!chat.pinned})});
    chat.pinned = result.pinned;
    if (active === chat && $("details").open) renderMembers();
    await loadChats(0);
    renderChats();
  } catch (error) { status(error.message); }
  finally { pin.disabled = false; }
};
$("info").onclick=()=>{ renderMembers(); $("details").showModal(); };
$("details").onclose=()=>{ $("detail-avatar").replaceChildren(); };
document.querySelectorAll("[data-close]").forEach(b=>b.onclick=()=>$(b.dataset.close).close());
function appearance(name){
  const value=["dark","light"].includes(name)?name:"system";
  document.documentElement.dataset.appearance=value;
  document.querySelectorAll("[data-theme]").forEach(b=>b.setAttribute("aria-pressed",String(b.dataset.theme===value)));
}
appearance(localStorage.getItem("obweb-appearance"));
document.querySelectorAll("[data-theme]").forEach(b=>b.onclick=()=>{appearance(b.dataset.theme);localStorage.setItem("obweb-appearance",b.dataset.theme);});
function showSync(s){
  if (!s) return;
  const date=s.last ? dates.format(new Date(s.last)) : "";
  const progress=s.processed?" · "+s.processed+" records":"";
  $("sync-status").textContent=(s.running?s.phase+progress:s.phase==="approval"?"Approval required":date?"Last synced "+date:"Sync conversations, contacts, and attachments from iCloud.")+
    (s.detail && !(s.phase==="approval" && s.detail.startsWith("Approve encrypted history with"))?" "+s.detail:"")+(s.skipped?" "+s.skipped+" unmatched records.":"");
  $("sync-now").hidden=s.phase==="approval";
  $("sync-now").disabled=!!s.running || syncRequest;
  $("sync-now").textContent=s.running?"Syncing…":"Sync Now";
  $("trust").hidden=s.phase!=="approval";
  if(s.phase==="approval"){
    const names=s.devices || [];
    if(JSON.stringify(names)!==$("device").dataset.options){
      $("device").replaceChildren(...names.map((n,i)=>new Option(n,String(i))));
      $("device").dataset.options=JSON.stringify(names);
    }
  }
}
async function readSettings(){
  const state=await request("api/session");
  if(!$("settings").open)return;
  session.readReceipts=!!state.readReceipts;if(!$("read-receipts").disabled)$("read-receipts").checked=session.readReceipts;
  $("account-handles").textContent=(state.handles || []).map(clean).join(" · ");
  showSync(state.sync);
  if(state.receiveIssue)$("mode").textContent=state.receiveIssue;
}
$("settings-button").onclick=()=>{
  $("settings").showModal();
  readSettings().catch(e=>status(e.message));
  settingsTimer=setInterval(()=>{if(!syncRequest)readSettings().catch(e=>status(e.message));},2500);
};
$("settings").onclose=()=>{clearInterval(settingsTimer);$("passcode").value="";};
async function sync(data){
  if(syncRequest)return;
  syncRequest=true;$("sync-now").disabled=true;
  try{showSync(await request("api/sync",{method:"POST",body:JSON.stringify(data)}));}
  catch(e){status(e.message);}
  finally{syncRequest=false;$("passcode").value="";readSettings().catch(e=>status(e.message));}
}
$("sync-now").onclick=()=>sync({});
$("trust").onsubmit=e=>{e.preventDefault();sync({device:Number($("device").value),passcode:$("passcode").value});};

async function showOriginal(parent) {
  const chat=active;
  const find=()=>Array.from($("messages").children).find(node=>node.dataset.messageId===parent);
  let original=find();
  if(!original && chat){
    try{
      const res=await request("api/locate?"+new URLSearchParams({chat:chat.id,id:parent}));
      if(active!==chat)return;
      await loadHistory(res.offset,true);
      if(active!==chat)return;
      original=find();
    }catch{status("The original message is unavailable in this inbox.");return;}
  }
  if(original){
    original.scrollIntoView({block:"center",behavior:"instant"});
    original.classList.add("highlight");
    setTimeout(()=>original.classList.remove("highlight"),1600);
  }
}

$("read-receipts").onchange=async e=>{
  const box=e.currentTarget;box.disabled=true;
  try {session.readReceipts=(await request("api/read-receipts",{method:"POST",body:JSON.stringify({on:box.checked})})).on;}
  catch(error){box.checked=!!session?.readReceipts;status(error.message);}finally{box.disabled=false;}
};
