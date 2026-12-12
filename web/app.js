"use strict";

const $ = id => document.getElementById(id);
const pageSize = 50;
let session, active, chats = [], messageOffset = 0, generation = 0;
let chatOffset = 0, renderedHistory = "";
let historyVersion = 0, listVersion = 0, statusTimer;
let loadedQuery = "", searchPage, inboxSearchTimer, selectedSearchMessage, historyJump;
const drafts = new Map(), sending = new Set(), failedDrafts = new Map();
let settingsTimer, syncRequest = false;
const replyTargets = new Map();
const apiHeaders = {"X-OBWeb":"1"};
const sessionTabs = typeof BroadcastChannel === "function" ? new BroadcastChannel("obweb-session") : null;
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
  clearTimeout(inboxSearchTimer);
  loadedQuery = "";
  searchPage = selectedSearchMessage = historyJump = null;
  chatOffset = messageOffset = 0;
  renderedHistory = "";
  resetFeatures();resetCall();clearTimeout(typingEnd);typingChat=null;receiptSeen.clear();$("typing-status").hidden=true;
  releaseMedia();
  clearPortraits();
  stopWatching();
  dismissAlerts();
  replyTargets.clear();
  clearInterval(settingsTimer);
  for (const id of ["settings","details","file-sheet","portrait-sheet","pin-menu","contact-editor","unmatched-sheet"]) $(id).close();
  $("unmatched-rows").replaceChildren();
  $("passcode").value = $("account-handles").textContent = $("detail-name").textContent = $("reply-preview").textContent = "";
  $("members").replaceChildren();
  $("device").replaceChildren();
  delete $("device").dataset.options;
  $("sync-status").textContent = $("address").value = "";
  $("thread-avatar").replaceChildren();
  $("history").hidden = $("reply-bar").hidden = $("info").hidden = $("thread-avatar").hidden = true;
  $("thread-empty").hidden = false;
  drafts.clear();showDraftFormatting();
  sending.clear();
  failedDrafts.clear();
  $("recover-draft").hidden = true;
  $("inbox").hidden = true;
  $("inbox").classList.remove("open");
  $("pair").hidden = false;
  $("retry-session").hidden = true;
  $("logout-error").textContent = "";
  $("setup-form").hidden = true;
  $("hardware-help").hidden = true;
  $("setup-fields").replaceChildren();
  $("pair-form").hidden = false;
  $("step-title").textContent = "OpenBubbles";
  $("step-help").textContent = "This browser will stay signed in until you log out in Settings.";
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
  if (!current) throw new Error("Session closed.");
  const result = await fetch(path, {
    ...options, redirect: "error", cache: "no-store",
    headers: {...apiHeaders, ...options.headers, ...(options.body && {"Content-Type": options.body instanceof Blob ? (options.body.type || "application/octet-stream") : "application/json"})},
  });
  if (session !== current) throw new Error("Session closed.");
  if (!result.headers.get("Content-Type")?.includes("application/json"))
    throw new Error("Open the inbox from your running OpenBubbles host.");
  const body = await result.json();
  if (session !== current) throw new Error("Session closed.");
  if (!result.ok) {
    if ([401, 403].includes(result.status)) disconnect(current.restoring ? "" : body.error);
    throw new Error(body.error || "Host request failed.");
  }
  return body;
}

function matchText(text, query) {
  const literal = query.replace(/[.*+?^$(){}|[\]\\]/g, "\\$&");
  return new RegExp(literal, "iu").exec(text);
}
function highlightMatch(node, text, query) {
  const match = matchText(text, query);
  if (match) node.replaceChildren(text.slice(0, match.index), element("mark", "", match[0]), text.slice(match.index + match[0].length));
}
function chatButton(chat, hit) {
    const button = element("button", "chat");
    button.type = "button";
    button.setAttribute("aria-current", String(active?.id === chat.id && (hit ? hit.id === selectedSearchMessage : !selectedSearchMessage)));
    const avatar = element("span", "avatar");
    fillAvatar(avatar,chat);
    avatar.setAttribute("aria-hidden", "true");
    const summary = element("span", "summary");
    const top = element("span", "summary-top");
    top.append(element("span","chat-name",chat.name));
    const time = hit ? hit.time : chat.time;
    if (time) top.append(element("time","list-time",listDate(time)));
    summary.append(top);
    const draft = !hit && !loadedQuery && drafts.get(chat.id)?.trim();
    const preview = draft || (hit ? hit.preview : chat.preview);
    if (preview) {
      const line = element("span", "preview", preview);
      if (draft) line.prepend(element("strong","draft-label","Draft "));
      if (hit) highlightMatch(line, preview, loadedQuery);
      summary.append(line);
    }
    button.append(avatar, summary);
    if (chat.unread && !hit) {
      const dot = element("span", "unread");
      dot.setAttribute("role", "img");
      dot.setAttribute("aria-label", "Unread");
      button.append(dot);
    }
    button.onclick = () => select(chat, hit?.id);
    return button;
}

function renderChats() {
  const filter = $("search").value.trim();
  if (filter !== loadedQuery) {
    $("chats").dataset.count = "short";
    $("chats").replaceChildren(element("p", "empty", "Searching…"));
    return;
  }
  const pins = element("div", "pinned-chats");
  pins.setAttribute("role","group");
  pins.setAttribute("aria-label","Pinned conversations");
  pins.ondragover = event => {
    if (event.dataTransfer.types.includes("application/x-obweb-chat")) event.preventDefault();
  };
  pins.ondrop = event => {
    const source = chats.find(c => c.id === event.dataTransfer.getData("application/x-obweb-chat"));
    if (!source) return;
    event.preventDefault();
    const dest = event.target.closest("button[data-chat]");
    if (!source.pinned) togglePin(source, pins);
    else if (dest) movePin(source.id, dest.dataset.chat);
  };
  const buttons = chats.map(chat => {
    const button = chatButton(chat);
    if (!filter) {
      button.draggable = true;
      button.ondragstart = event => {
        event.dataTransfer.setData("application/x-obweb-chat", chat.id);
        event.dataTransfer.effectAllowed = "move";
      };
    }
    if (chat.pinned && !filter) {
      button.classList.add("pinned");
      button.title = chat.name;
      button.setAttribute("aria-label", chat.name + (chat.unread ? ", unread" : ""));
      pins.append(button);
      if (chat.members?.length === 1 && !chat.name.startsWith("Maybe: ") && !/[+@0-9]/.test(chat.name))
        button.querySelector(".chat-name").textContent = chat.name.split(/\s+/)[0];
      const typing = !!chat.typing?.length;
      if (!editingPins && (typing || (chat.unread && !chat.previewMine && chat.preview))) {
        const activity = element("span", typing ? "pin-activity typing" : "pin-activity",
          typing ? "•••" : chat.preview);
        activity.setAttribute("aria-hidden", "true");
        button.append(activity);
        button.setAttribute("aria-label", chat.name + (typing ? ", typing" : ", unread, " + chat.preview));
      }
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
    button.oncontextmenu = event => {
      event.preventDefault();
      openPinMenu(chat, button, event.clientX, event.clientY);
    };
    button.addEventListener("keydown", event => {
      if (event.key === "ContextMenu" || (event.shiftKey && event.key === "F10")) {
        event.preventDefault();
        openPinMenu(chat, button);
      }
    });
    return button;
  });
  const regular = buttons.filter(button => !button.classList.contains("pinned"));
  if (!pins.childElementCount && !chatOffset && !filter && buttons.length && !editingPins) {
    const add = element("button", "first-pin");
    add.type = "button";
    const icon = element("span", "pin-placeholder", "+");
    icon.setAttribute("aria-hidden", "true");
    add.append(icon, element("span", "", "Add a pin"));
    add.onclick = () => {
      editPins(true);
      $("chats").querySelector(".row-pin")?.focus();
    };
    pins.append(add);
  }
  const children = pins.childElementCount ? [pins, ...regular] : regular;
  if (filter && buttons.length) children.unshift(element("h2", "search-section", "Conversations"));
  const hits = searchPage?.messages || [];
  if (hits.length) {
    children.push(element("h2", "search-section", "Messages"));
    for (const hit of hits) children.push(chatButton(searchPage.threads[hit.chat_id], hit));
  }
  const count = buttons.length + hits.length;
  if (!count) children.push(element("p", filter ? "empty no-match" : "empty", filter ? "No results." : "No conversations yet."));
  $("chats").replaceChildren(...children);
  $("chats").dataset.count = count > 6 ? "full" : count ? "short" : "empty";
}

async function movePin(chat,before,focus) {
  if(chat===before)return;
  try {
    await request("api/move-pin?"+new URLSearchParams({chat}),{method:"POST",body:JSON.stringify({before})});
    await loadChats();
    if(focus)$("chats").querySelector('[data-chat="'+CSS.escape(focus)+'"]')?.focus();
  } catch(e){status(e.message);}
}

function openPinMenu(chat, origin, x, y) {
  const menu = $("pin-menu"), action = $("pin-menu-action");
  action.textContent = chat.pinned ? "Unpin conversation" : "Pin conversation";
  action.onclick = async () => {
    menu.close();
    await togglePin(chat, origin);
    $("chats").querySelector('[data-chat="'+CSS.escape(chat.id)+'"]')?.focus();
  };
  menu.showModal();
  const rect = origin.getBoundingClientRect();
  menu.style.left = Math.max(6, Math.min(x || rect.left, innerWidth - menu.offsetWidth - 6)) + "px";
  menu.style.top = Math.max(6, Math.min(y || rect.bottom, innerHeight - menu.offsetHeight - 6)) + "px";
  action.focus();
}
$("pin-menu-edit").onclick = () => {
  $("pin-menu").close();
  editPins(true);
  $("manage-pins").focus();
};
$("pin-menu").onclick = event => {
  if (event.target === $("pin-menu")) $("pin-menu").close();
};
async function loadChats(offset = 0, refreshList = false) {
  const current = session, version = ++listVersion;
  const query = $("search").value.trim();
  const result = await request(query ? "api/search?" + new URLSearchParams({q: query, offset}) : "api/chats?offset=" + offset);
  if (session !== current || version !== listVersion || $("search").value.trim() !== query) return;
  const rows = query ? result.chats : result;
  const nextPage = query ? result : null;
  const pageChanged = query !== loadedQuery || chatOffset !== offset;
  const changed = pageChanged || JSON.stringify(chats) !== JSON.stringify(rows) || JSON.stringify(searchPage) !== JSON.stringify(nextPage);
  const refreshed = changed && active && (rows.find(chat => chat.id === active.id) || nextPage?.threads[active.id]);
  if (refreshed) {
    Object.assign(active, refreshed);showTyping();
    $("title").textContent = active.name;
    fillAvatar($("thread-avatar"), active);
    if ($("details").open) renderMembers();
  }
  chats = rows;
  chatOffset = offset;
  loadedQuery = query;
  searchPage = nextPage;
  $("recent-chats").hidden = !offset;
  $("recent-chats").textContent = query ? "Previous results" : "Recent conversations";
  $("more-chats").textContent = query ? "More results" : "More conversations";
  $("more-chats").hidden = query ? !result.more : rows.length < pageSize;
  if (refreshList || changed || !$("chats").childElementCount) renderChats();
  if (pageChanged) $("chats").scrollTop = 0;
}

function expandParts(row) {
  if (!row.parts?.length) return [row];
  return row.parts.map((part, index) => {
    const files = [],
      runs = part.runs.map((run) => {
        if (!run.file) return run;
        const file = (row.files || []).find((f) => f.record === run.file || f.guid === run.file);
        if (file) files.push(file);
        return { ...run, attachment: file };
      });
    const text = part.withdrawn
      ? "Message unsent"
      : runs.map((r) => r.text ?? r.name ?? r.attachment?.name ?? "Attachment").join("");
    return {
      ...row,
      part: part.part,
      runs,
      index,
      files,
      text,
      withdrawn: part.withdrawn,
      edits: part.edits,
      edited: part.edited,
      replyCount: part.replyCount || 0,
      reactions: row.reactions?.filter((r) => r.part === part.part),
    };
  });
}
function renderBody(bubble, row, thread = false) {
  if (row.withdrawn) {
    bubble.textContent = "Message unsent";
    return;
  }
  const value = row.text?.trim();
  if (graphemes && value && value.length < 96 && !row.files?.length &&
      !row.runs?.some(run => run.subject || run.file) && effectFor(row.effect)?.name !== "Invisible Ink") {
    const symbols = Array.from(graphemes.segment(value), part => part.segment).filter(symbol => symbol.trim());
    if (symbols.length <= 3 && symbols.every(symbol => /[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]/u.test(symbol)))
      bubble.classList.add("emoji-only");
  }
  if (!row.runs) {
    const files = row.files || [];
    const fileOnly = files.length && (row.text === "Attachment" || row.text === files[0].name);
    if (!fileOnly) bubble.textContent = row.text;
    if (fileOnly) bubble.classList.add("file-only");
    for (const file of files) appendFile(file);
    return;
  }
  if (row.runs.length && row.runs.every((r) => r.file)) bubble.classList.add("file-only");
  for (const run of row.runs) {
    if (run.subject) bubble.append(element("strong", "message-subject", run.subject));
    if (run.file) {
      if (run.attachment) appendFile(run.attachment);
      else bubble.append(run.name || "Attachment");
    } else appendStyledText(bubble, run.text || "", run.styles);
  }
  function appendFile(file) {
    bubble.append(attachmentElement(file, row, thread));
  }
}
const messageClock = new Intl.DateTimeFormat(undefined,{hour:"numeric",minute:"2-digit"});
function renderMessages(rows, unreadLatest, live) {
  const ordered = rows.slice().reverse().flatMap(expandParts), items = [];
  const old = live ? $("messages").querySelectorAll("[data-message-id]") : [];
  const previous = old[old.length-1]?.dataset.messageId;
  const boundaryIndex = previous ? ordered.findLastIndex(row => row.id === previous) : -1;
  const badges = new Map();
  for (const li of old) {
    const badge = li.querySelector(".reaction-badge");
    badges.set(li.dataset.messageId + ":" + li.dataset.part, badge?.getAttribute("aria-label"));
  }
  const lastOutbound = ordered.slice().reverse().find(row => row.mine && row.renamedTo == null);
  ordered.forEach((row,index) => {
    const prev=ordered[index-1], next=ordered[index+1];
    const boundary=!prev || Math.abs(row.time-prev.time)>3600000 || new Date(row.time).toDateString()!==new Date(prev.time).toDateString();
    if (boundary && row.time) items.push(dateDivider(row.time));
    if (row.renamedTo != null) {
      const actor = row.mine ? "You" : clean(row.display_sender || row.sender);
      const note = element("li", "group-event", actor + (row.renamedTo ? " named the group “" + row.renamedTo + "”" : " removed the group name"));
      note.dataset.messageId = row.id;
      items.push(note);
      return;
    }
    const li = element("li", row.mine ? "mine" : "");
    const joined=!row.parent && prev && prev.renamedTo==null && !boundary && prev.mine===row.mine && prev.sender===row.sender && row.time-prev.time<120000;
    const last=!next || next.renamedTo!=null || next.parent || next.mine!==row.mine || next.sender!==row.sender || next.time-row.time>=120000;
    li.classList.toggle("joined",Boolean(joined));
    li.classList.toggle("last",last);
    if (!row.mine && !joined && (active?.members?.length>1)) li.append(element("span","sender",clean(row.display_sender || row.sender)));
    if (row.parent && !row.index) {
      const quote=element("blockquote","quote");
      const quoted=element("button","quoted-message");
      quoted.type="button";
      const author = row.quote_mine === 1 ? "you" : clean(row.quote_sender || "earlier message");
      const excerpt = row.quote || "Earlier message";
      quoted.setAttribute("aria-label", "Reply to " + author + ". " + excerpt + ". Show original message");
      if (active?.members?.length > 1) quoted.append(element("span","quote-label", "Reply to " + author));
      quoted.append(element("span","quote-text",excerpt));
      quoted.title="Show original message";
      quoted.onclick=()=>showOriginal(row.parent, row.replyPart?.split(":")[0]);
      li.classList.add("with-quote",row.quote_mine===1?"quote-outgoing":"quote-incoming");
      quote.append(quoted);
      if (row.threadCount) {
        const count=element("button","quote-count",row.threadCount+(row.threadCount===1?" Reply":" Replies"));
        count.onclick=()=>openThread(row);quote.append(count);
      }
      li.append(quote);
    }
    li.dataset.messageId=row.id || "";
    if(row.part!=null)li.dataset.part=row.part;
    const line=element("div","bubble-line");
    const bubble=element("div","bubble");
    renderBody(bubble,row);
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
    if (row.time) {
      const stamp = element("time","message-time",messageClock.format(row.time));
      stamp.dateTime = new Date(row.time).toISOString();
      li.append(stamp);
    }
    const labels={failed:"Not sent",sending:"Sending…",unconfirmed:"Unconfirmed",sent:"Sent",delivered:"Delivered",read:"Read"};
    if (row.mine && (row === lastOutbound || row.failed)) li.append(element("p","meta",labels[row.status] || ""));
    decorateMessage(row,li,bubble, row.id === unreadLatest);
    if (boundaryIndex >= 0 && index > boundaryIndex && index >= ordered.length-4)
      line.classList.add("arriving");
    const badge = line.querySelector(".reaction-badge"), key = row.id + ":" + row.part;
    if (badge && badges.has(key) && badges.get(key) !== badge.getAttribute("aria-label"))
      badge.classList.add("added");
    items.push(li);
  });
  $("messages").replaceChildren(...items);
  releaseMedia(true);
  if (!items.length) $("messages").append(element("li", "empty", "No messages on this page."));
}

// One gesture owns a press until it becomes a scroll, swipe or long press.
let swipe;
const transcript = $("messages");
function finishSwipe() {
  clearTimeout(swipe?.timer);
  swipe = null;
  transcript.classList.remove("show-times");
}
transcript.addEventListener("pointerdown", event => {
  finishSwipe();
  const line = event.target.closest(".bubble-line");
  if (!event.isPrimary || event.button !== 0 || !line ||
      event.target.closest("a, audio, video, button:not(.media-preview)")) return;
  const actions = line.querySelector(".message-actions-key");
  if (!actions) return;
  const start = swipe = {line, x:event.clientX, y:event.clientY, id:event.pointerId, touch:event.pointerType !== "mouse"};
  start.timer = setTimeout(() => {
    finishSwipe();
    if (!line.isConnected || document.hidden || document.querySelector("dialog[open]")) return;
    actions.click();
  }, 450);
});
document.addEventListener("pointermove", event => {
  if (!swipe || swipe.id !== event.pointerId) return;
  const distance = swipe.x - event.clientX, dy = Math.abs(event.clientY - swipe.y);
  if (Math.hypot(distance,dy) < 10) return;
  clearTimeout(swipe.timer);
  if (!swipe.touch || dy > Math.abs(distance)) return finishSwipe();
  transcript.classList.toggle("show-times", distance > 12);
});
for (const event of ["pointercancel","lostpointercapture","visibilitychange"])
  document.addEventListener(event, finishSwipe);
window.addEventListener("blur", finishSwipe);
$("history").addEventListener("scroll",finishSwipe);
document.addEventListener("pointerup", event => {
  const start = swipe;
  finishSwipe();
  if (!start?.touch || start.id !== event.pointerId || !start.line.isConnected) return;
  if (event.clientX - start.x > 48 && Math.abs(event.clientY - start.y) < 26)
    start.line.querySelector(".reply-action")?.click();
});

async function loadHistory(offset = messageOffset, jump = false, readLatest = true) {
  if (!active) return;
  const chat = active, current = session, version = ++historyVersion;
  const openingUnread = !offset && chat.unread;
  const rows = await request("api/messages?" + new URLSearchParams({chat: chat.id, offset}));
  if (session !== current || active !== chat || version !== historyVersion) return;
  const pane = $("history");
  const atBottom = pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 40;
  const live = !messageOffset && !offset && !!renderedHistory;
  messageOffset = offset;
  $("more-messages").hidden = rows.length < pageSize;
  const snapshot = JSON.stringify(rows);
  if (renderedHistory !== snapshot) {
    renderMessages(rows, openingUnread && !rows[0]?.mine ? rows[0]?.id : null, live);
    renderedHistory = snapshot;
  }
  if (jump || atBottom) pane.scrollTop = offset && jump ? 0 : pane.scrollHeight;
  updateJumpButton();
  if(readLatest && session.readReceipts && !offset && !document.hidden && (atBottom||jump) && chat.members?.length===1){
    const recent=rows.find(r=>!r.mine);
    if(recent && receiptSeen.get(chat.id)!==recent.id){
      receiptSeen.set(chat.id,recent.id);
      sendSignal(chat,{action:"read",id:recent.id}).catch(()=>{if(session===current)receiptSeen.delete(chat.id);});
    }
  }
}

function select(chat, searchMessage) {
  if (active?.id !== chat.id) {releaseMedia();stopEffects();}
  if(active?.id!==chat.id)stopTyping();
  active = chat;showTyping();
  selectedSearchMessage = searchMessage;
  historyJump = null;
  historyVersion++;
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
  if (searchMessage) showOriginal(searchMessage, null, loadedQuery);
  else loadHistory(0, true).catch(error => { if (active === chat) status(error.message); });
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
    session.readReceipts=!!state.readReceipts;session.handles=state.handles || [];
    const current = session;
    await loadChats();
    if (session !== current) return;
    $("pair").hidden = true;
    $("inbox").hidden = false;
    updateCall(state.call);
    startWatching();
    $("setup-fields").replaceChildren();
    session.syncApproval = state.sync?.phase === "approval";
    $("mode").textContent = session.syncApproval ? "iCloud approval needed" : "";
    if (!restoreAlerts()) {
      if (chats.length && !matchMedia("(max-width:650px)").matches) select(chats[0]);
      else $("new-chat").focus();
    }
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
async function connect(key) {
  if (!window.isSecureContext || location.protocol === "file:") {
    disconnect("Open this server over HTTPS or localhost.");
    return;
  }
  const attempt = ++generation;
  session = {restoring: key == null};
  $("retry-session").hidden = true;
  $("pair-form").hidden = true;
  $("step-help").textContent = "Connecting…";
  $("key").value = $("pair-error").textContent = "";
  try {
    const state = await request("api/session", {
      method:"POST", headers:key == null ? {} : {Authorization:"Bearer " + key}
    });
    if (generation !== attempt) return;
    session.restoring = false;
    await showStep(state);
  } catch (error) {
    if (generation !== attempt) return;
    disconnect(error.message);
    if (key == null) {
      $("pair-form").hidden = true;
      $("step-help").textContent = "Couldn’t reconnect to your server.";
      $("retry-session").hidden = false;
      $("retry-session").focus();
    }
  }
}
$("retry-session").onclick = () => connect();
window.addEventListener("DOMContentLoaded", () => connect());
window.addEventListener("pageshow", event => {
  if (event.persisted) location.reload();
});
if (sessionTabs) sessionTabs.onmessage = event => {
  if (event.data === "logout" && session) disconnect();
};
$("pair-form").onsubmit = event => {
  event.preventDefault();
  connect($("key").value.trim());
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
let contactTimer, contactIndex = -1, chosenRecipients = [];
const addressInput = $("address"), choices = $("contact-choices");
function clearChoices() {
  clearTimeout(contactTimer);
  contactIndex = -1;
  choices.replaceChildren();
  addressInput.removeAttribute("aria-activedescendant");
  addressInput.setAttribute("aria-expanded","false");
}
function renderRecipients() {
  $("recipients").replaceChildren(...chosenRecipients.map(address => {
    const b = element("button","recipient-chip");
    b.type = "button";
    b.append(element("span","",address), "×");
    b.title = address;
    b.setAttribute("aria-label","Remove " + address);
    b.onclick = () => {
      chosenRecipients = chosenRecipients.filter(s => s !== address);
      renderRecipients();
      addressInput.focus();
    };
    return b;
  }));
  addressInput.required = !chosenRecipients.length;
}
function addRecipient(value) {
  if (!value) return;
  if (!chosenRecipients.includes(value)) chosenRecipients.push(value);
  clearChoices();
  renderRecipients();
  $("recipients").scrollTop = $("recipients").scrollHeight;
  addressInput.value = $("address-error").textContent = "";
  addressInput.focus();
}
$("add-recipient").onclick = () => addRecipient(addressInput.value.trim());
addressInput.oninput = () => {
  clearChoices();
  $("address-error").textContent = "";
  const term = addressInput.value.trim();
  if (!term) return;
  contactTimer = setTimeout(async () => {
    try {
      const rows = await request("api/contacts?" + new URLSearchParams({q:term}));
      if (!$("recipient").open || addressInput.value.trim() !== term) return;
      clearChoices();
      for (const row of rows) {
        const value = clean(row.address);
        if (chosenRecipients.includes(value)) continue;
        const item = element("button"), avatar = element("span"), label = element("span");
        item.type = "button";
        item.tabIndex = -1;
        item.id = "choice-" + choices.childElementCount;
        item.setAttribute("role","option");
        item.setAttribute("aria-selected","false");
        avatar.setAttribute("aria-hidden","true");
        fillAvatar(avatar, chats.find(c => c.id === row.address) || {id:row.address,name:row.name});
        label.append(element("strong","",row.name), element("small","",value));
        item.append(avatar,label);
        item.onclick = () => addRecipient(value);
        choices.append(item);
      }
      addressInput.setAttribute("aria-expanded", String(!!choices.childElementCount));
    } catch (error) {
      if ($("recipient").open && addressInput.value.trim() === term) $("address-error").textContent = error.message;
    }
  }, 120);
};
addressInput.onkeydown = e => {
  const count = choices.childElementCount;
  if (!count || e.isComposing) return;
  if (e.key === "Escape") {
    e.preventDefault();
    clearChoices();
  } else if (e.key === "Enter" && contactIndex >= 0) {
    e.preventDefault();
    choices.children[contactIndex].click();
  } else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
    e.preventDefault();
    choices.children[contactIndex]?.setAttribute("aria-selected","false");
    contactIndex = e.key === "ArrowDown" ? (contactIndex + 1) % count : (contactIndex <= 0 ? count : contactIndex) - 1;
    const item = choices.children[contactIndex];
    item.setAttribute("aria-selected","true");
    addressInput.setAttribute("aria-activedescendant",item.id);
    item.scrollIntoView({block:"nearest"});
  }
};
$("recipient").addEventListener("close", () => {
  clearChoices();
  chosenRecipients = [];
  renderRecipients();
  addressInput.value = "";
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
$("disconnect").onclick = async () => {
  $("disconnect").disabled = true;
  $("logout-error").textContent = "";
  try {
    await request("api/session", {method:"DELETE"});
    sessionTabs?.postMessage("logout");
    disconnect();
  } catch {
    if (session) $("logout-error").textContent = "Couldn’t log out. Reconnect to the server and try again.";
  } finally {
    $("disconnect").disabled = false;
  }
};
$("search").oninput = () => {
  clearTimeout(inboxSearchTimer);
  listVersion++;
  selectedSearchMessage = null;
  $("recent-chats").hidden = $("more-chats").hidden = true;
  renderChats();
  const query = $("search").value.trim();
  inboxSearchTimer = setTimeout(() => loadChats(0, true).catch(error => {
    if (session && query === $("search").value.trim()) {
      $("chats").replaceChildren(element("p", "empty", error.message));
    }
  }), query ? 160 : 0);
};
document.addEventListener("keydown", event => {
  if (!session || $("inbox").hidden || document.querySelector("dialog[open]")) return;
  const search = $("search");
  if ((event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === "f") {
    event.preventDefault();
    if (matchMedia("(max-width:650px)").matches) $("inbox").classList.remove("open");
    search.focus();
    search.select();
  } else if (event.key === "Escape" && event.target === search && search.value) {
    event.preventDefault();
    search.value = "";
    search.dispatchEvent(new Event("input"));
  }
});
$("back").onclick = () => {
  stopTyping();
  $("inbox").classList.remove("open");
  renderChats();
  $("search").focus();
};
$("recent-chats").onclick = () => loadChats(loadedQuery ? Math.max(0, chatOffset-pageSize) : 0).catch(error => status(error.message));
$("more-chats").onclick = () => loadChats(chatOffset + pageSize).catch(error => status(error.message));
$("more-messages").onclick = () => loadHistory(messageOffset + pageSize, true).catch(error => status(error.message));
function updateJumpButton() {
  const pane = $("history");
  $("latest").hidden = !active || (!messageOffset && pane.scrollHeight - pane.clientHeight - pane.scrollTop < 120);
}
$("history").addEventListener("scroll", updateJumpButton, {passive:true});
new ResizeObserver(updateJumpButton).observe($("history"));
$("latest").onclick = () => {
  if (messageOffset) loadHistory(0, true).catch(error => status(error.message));
  else $("history").scrollTo({top:$("history").scrollHeight, behavior:matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth"});
};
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
// Older browsers need a measured row count for soft wraps.
const draft = $("draft");
function fitDraft() {
  if (CSS.supports("field-sizing", "content") || !draft.clientWidth) return;
  const scroll = draft.scrollTop;
  draft.rows = 1;
  const line = parseFloat(getComputedStyle(draft).lineHeight);
  draft.rows = Math.min(5, 1 + Math.round((draft.scrollHeight - draft.clientHeight) / line));
  draft.scrollTop = draft.selectionEnd === draft.value.length ? draft.scrollHeight : scroll;
}
if (!CSS.supports("field-sizing", "content")) {
  let width;
  new ResizeObserver(([entry]) => {
    if (width !== entry.contentRect.width) {
      width = entry.contentRect.width;
      fitDraft();
    }
  }).observe(draft);
}
function updateComposer(){
  showDraftFormatting();
  showDraftEffect();
  const hasText = !!draft.value.trim();
  $("mic").hidden = hasText;
  $("send").hidden = !hasText;
  $("send").disabled = !hasText || sending.has(active?.id);
  $("recover-draft").hidden = !failedDrafts.get(active?.id)?.length;
  fitDraft();
}
function takeDraft(id) {
  const saved = {text:drafts.get(id) || "", reply:replyTargets.get(id),
    spans:draftFormats.get(id), choice:draftEffects.get(id)};
  for (const map of [drafts, replyTargets, draftFormats, draftEffects]) map.delete(id);
  return saved;
}
function putDraft(id, saved) {
  drafts.set(id, saved.text);
  if (saved.reply) replyTargets.set(id, saved.reply);
  if (saved.spans) draftFormats.set(id, saved.spans);
  if (saved.choice !== undefined) draftEffects.set(id, saved.choice);
  if (active?.id === id) {
    draft.value = saved.text;
    renderReply();
    updateComposer();
  }
  renderChats();
}
function hasDraft(id) {
  return drafts.get(id) || replyTargets.has(id) || draftEffects.has(id);
}
$("recover-draft").onclick = () => {
  const id = active.id, queue = failedDrafts.get(id);
  const earlier = queue.shift();
  if (hasDraft(id)) queue.push(takeDraft(id));
  putDraft(id, earlier);
  draft.focus();
};
$("draft").oninput = () => {
  if (active) {
    updateDraftFormat();
    if (draftEffects.get(active.id) === "" && drafts.get(active.id) !== $("draft").value)
      draftEffects.delete(active.id);
    drafts.set(active.id, $("draft").value);
  }
  typeInChat();
  updateComposer();
};
$("composer").onsubmit = async event => {
  event.preventDefault();
  const chat = active, current = session, text = $("draft").value;
  if (!chat || !text.trim() || sending.has(chat.id)) return;
  const effect = composeEffect(chat.id, text)?.id;
  const saved = takeDraft(chat.id);
  saved.text = text;
  const {reply, spans} = saved;
  stopTyping();
  sending.add(chat.id);
  draft.value = "";
  renderReply();
  updateComposer();
  renderChats();
  draft.focus({preventScroll:true});
  try {
    await request("api/messages?" + new URLSearchParams({chat: chat.id}), {
      method: "POST", body: JSON.stringify({text,parent:reply?.id,part:reply?.part,effect,spans})
    });
    if (session !== current) return;
    status("");
  } catch (error) {
    if (session !== current) return;
    if (hasDraft(chat.id)) {
      if (!failedDrafts.has(chat.id)) failedDrafts.set(chat.id, []);
      failedDrafts.get(chat.id).push(saved);
    } else putDraft(chat.id, saved);
    status(error.message + " Check the conversation before retrying.");
    return;
  } finally {
    if (session === current) {
      sending.delete(chat.id);
      if (active?.id === chat.id) updateComposer();
    }
  }
  if (active?.id === chat.id) loadHistory(0, true).catch(error => status(error.message));
};

// Keep one authenticated wait open. SQLite commits wake it immediately.
let watchController;
function stopWatching() {
  watchController?.abort();
  watchController = null;
}
async function startWatching() {
  if (!session || $("inbox").hidden || (document.hidden && !notificationMode()) || watchController) return;
  const current = session, controller = new AbortController();
  watchController = controller;
  let revision;
  while (watchController === controller && session === current) {
    try {
      const mode = notificationMode();
      const query = new URLSearchParams();
      if (revision != null) query.set("since", revision);
      if (mode) query.set("alerts", mode);
      const next = await request("api/changes?" + query, {signal:controller.signal});
      if (watchController !== controller) break;
      if (!Number.isSafeInteger(next.revision)) throw Error("Invalid update.");
      if ("call" in next)updateCall(next.call);
      sendAlerts(next, current).catch(() => notificationSettings("Couldn’t show an alert. Check browser permissions."));
      // Background alerts must never fetch or mark message history as read.
      if (document.hidden) { revision = next.revision; continue; }
      if (next.revision === revision) continue;
      const reads = [];
      if (chatOffset === 0) reads.push(loadChats());
      if (active && !historyJump && messageOffset === 0 && (!matchMedia("(max-width:650px)").matches || $("inbox").classList.contains("open"))) reads.push(loadHistory());
      if ($("thread-sheet").open) reads.push(refreshReplies());
      await Promise.all(reads);
      revision = next.revision;
      if (watchController === controller && $("mode").textContent === "Reconnecting…")
        $("mode").textContent = current.syncApproval ? "iCloud approval needed" : "";
    } catch {
      if (watchController !== controller) break;
      $("mode").textContent = "Reconnecting…";
      await new Promise(resolve => setTimeout(resolve, 1800));
    }
  }
}
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) { stopWatching(); startWatching(); }
});

const picker = $("file-picker");
let fileTarget;
// Compose menu: a real menu button whose items open the file picker with a type filter.
const attachMenu = $("attach-menu"), attachItems = [...attachMenu.querySelectorAll("[role=menuitem]")];
function setAttachMenu(open, focus = 0) {
  attachMenu.hidden = !open;
  $("attach").setAttribute("aria-expanded", String(open));
  if (open) attachItems.filter(item => item.getClientRects().length).at(focus)?.focus();
}
$("attach").onclick = () => setAttachMenu(attachMenu.hidden);
$("attach").onkeydown = event => {
  if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
  event.preventDefault();
  setAttachMenu(true, event.key === "ArrowUp" ? -1 : 0);
};
attachMenu.onkeydown = event => {
  const visible = attachItems.filter(item => item.getClientRects().length);
  const index = visible.indexOf(document.activeElement), count = visible.length;
  const move = {ArrowDown: index + 1, ArrowUp: index - 1, Home: 0, End: count - 1}[event.key];
  if (move != null) { event.preventDefault(); visible[(move + count) % count].focus(); }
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
  const files = Array.from(picker.files);
  picker.value = "";
  if (files.length) queueFile(files, picker.dataset.kind || null);
};
const fileSheet = $("file-sheet"), previewList = $("file-previews");
function releaseUploadPreviews() {
  for (const img of previewList.querySelectorAll("img")) URL.revokeObjectURL(img.src);
  previewList.replaceChildren();
}
function showUpload() {
  releaseUploadPreviews();
  const {files,chat} = fileTarget;
  $("file-title").textContent = files.length === 1 ? "Send attachment" : "Send attachments";
  $("file-description").textContent = files.length === 1 ? files[0].name + " · " + chat.name : "To " + chat.name;
  $("file-send").textContent = files.length === 1 ? "Send" : "Send " + files.length;
  for (const file of files) {
    const photo = /^image\/(jpeg|png|gif|webp|avif|heif|heic|bmp)$/i.test(file.type) ||
      /\.(jpe?g|png|gif|webp|avif|hei[fc]|bmp)$/i.test(file.name);
    if (!photo && files.length === 1) continue;
    const tile = element("div","upload-tile");
    if (photo) {
      const image = new Image();
      image.alt = file.name;
      image.src = URL.createObjectURL(file);
      image.onerror = () => {
        URL.revokeObjectURL(image.src);
        image.replaceWith(element("span","",files.length === 1 ? "Preview unavailable" : file.name + " · Preview unavailable"));
      };
      tile.append(image);
    } else tile.append(element("span","",file.name));
    if (files.length > 1) {
      const remove = element("button","icon-button","×");
      remove.type = "button";
      remove.setAttribute("aria-label","Remove " + file.name);
      remove.onclick = () => {
        files.splice(files.indexOf(file),1);
        showUpload();
      };
      tile.append(remove);
    }
    previewList.append(tile);
  }
}
function queueFile(value,kind = null) {
  if (!active || fileSheet.open) return;
  const files = Array.isArray(value) ? value : [value];
  if (!files.length || files.some(f => !f.size)) return status("This file is empty. Choose a saved image or file.");
  if (files.some(f => f.size > 50 * 1024 * 1024)) return status("Maximum file size is 50 MB per attachment.");
  fileTarget = {chat:active, reply:replyTargets.get(active.id), effect:draftEffects.get(active.id), kind, files};
  $("file-error").textContent = "";
  showUpload();
  fileSheet.showModal();
}
function acceptsTransfer() {
  return active && !$("inbox").hidden && $("thread").getClientRects().length && !document.querySelector("dialog[open]");
}
function queueTransferredFiles(event) {
  const data = event.clipboardData || event.dataTransfer;
  if (!data || !acceptsTransfer()) return;
  const files = Array.from(data.files || []);
  if (!files.length) {
    for (const item of data.items || []) {
      const file = item.kind === "file" && item.getAsFile();
      if (file) files.push(file);
    }
  }
  if (!files.length && data.types.includes("text/html")) {
    // Templates stay inert. Never load a remote URL supplied by clipboard HTML.
    const template = document.createElement("template");
    template.innerHTML = data.getData("text/html");
    const image = template.content.querySelector("img");
    const src = image?.getAttribute("src") || "";
    const inline = /^data:image\/(png|jpeg|webp|gif|avif);base64,/i.exec(src);
    if (inline && !template.content.textContent.trim() && template.content.querySelectorAll("img").length === 1) {
      event.preventDefault();
      if (src.length > 70 * 1024 * 1024) return status("Maximum file size is 50 MB.");
      try {
        const raw = atob(src.slice(inline[0].length)), bytes = new Uint8Array(raw.length);
        for (let i=0; i<raw.length; i++) bytes[i] = raw.charCodeAt(i);
        files.push(new File([bytes],"image." + inline[1],{type:"image/" + inline[1]}));
      } catch { return status("Couldn’t read the image. Try copying it again."); }
    } else if (image && (event.type === "drop" || !data.getData("text/plain"))) {
      event.preventDefault();
      return status("Only an image link came through. Choose Copy image, then paste it here.");
    }
  }
  if (!files.length && event.type === "drop" && data.types.includes("text/uri-list") && event.target !== $("draft")) {
    event.preventDefault();
    return status("Only a link came through. To attach a photo, copy the image or drop a saved file.");
  }
  if (!files.length) return;
  event.preventDefault();
  queueFile(files);
}
document.addEventListener("paste", event => {
  if (event.target !== $("draft") && event.target.closest?.("input,textarea,[contenteditable]")) return;
  queueTransferredFiles(event);
});
const threadPane = $("thread");
threadPane.addEventListener("dragover", event => {
  if (!acceptsTransfer() || !event.dataTransfer.types.some(t => ["Files","text/html","text/uri-list"].includes(t))) return;
  event.preventDefault();
  threadPane.classList.add("drop-ready");
});
threadPane.addEventListener("dragleave", event => {
  if (!threadPane.contains(event.relatedTarget)) threadPane.classList.remove("drop-ready");
});
document.addEventListener("dragend", () => threadPane.classList.remove("drop-ready"));
document.addEventListener("drop", event => {
  threadPane.classList.remove("drop-ready");
  if (threadPane.contains(event.target)) queueTransferredFiles(event);
  if (event.dataTransfer?.types.includes("Files")) event.preventDefault();
});
$("file-form").onsubmit = async event => {
  event.preventDefault();
  const target = fileTarget, current = session, send = $("file-send");
  if (!target || send.disabled) return;
  const {chat, reply, files} = target;
  const total = files.length;
  $("file-error").textContent = "";
  send.disabled = true;
  previewList.inert = true;
  try {
    while (files.length && fileTarget === target && fileSheet.open && current === session) {
      const file = files[0], query = new URLSearchParams({chat:chat.id, name:file.name});
      if (reply?.id) query.set("parent", reply.id);
      if (reply?.part != null) query.set("part", reply.part);
      if (target.effect) query.set("effect", target.effect);
      if (target.kind) query.set("kind", target.kind);
      send.textContent = total === 1 ? "Sending…" : "Sending " + (total - files.length + 1) + " of " + total;
      await request("api/files?" + query, {method:"POST", body:file});
      files.shift();
      if (replyTargets.get(chat.id) === reply) replyTargets.delete(chat.id);
      if (draftEffects.get(chat.id) === target.effect) draftEffects.delete(chat.id);
      if (active === chat) { renderReply(); showDraftEffect(); }
    }
    if (fileTarget === target) fileSheet.close();
  } catch (error) {
    if (current === session) {
      const message = error.message + " Check the conversation before retrying.";
      if (fileTarget === target && fileSheet.open) {
        showUpload();
        $("file-error").textContent = message;
      } else status(message);
    }
  } finally {
    send.disabled = false;
    previewList.inert = false;
    if (current === session && active === chat && files.length < total)
      loadHistory(0,true).catch(error => status(error.message));
  }
};
fileSheet.onclose = () => {
  if (fileSheet.open) return;
  releaseUploadPreviews();
  fileTarget = null;
  $("file-description").textContent = "";
};

function clean(address) { return (address || "").replace(/^(tel:|mailto:)/,""); }
const portraits = new Map();
function clearPortraits() {
  for (const entry of portraits.values()) if(entry.url)URL.revokeObjectURL(entry.url);
  portraits.clear();
}
// Apple contact photos carry a square crop whose origin is the bottom-left corner.
async function cropApplePortrait(blob,crop) {
  const [x,y,size]=(crop||"").split(",").map(Number);
  if(!(size>0) || typeof createImageBitmap!=="function")return blob;
  try {
    const source=await createImageBitmap(blob);
    const sx=Math.max(0,Math.min(x,source.width-1)), sy=Math.max(0,Math.min(source.height-y-size,source.height-1));
    const side=Math.max(1,Math.min(size,source.width-sx,source.height-sy)), out=Math.min(side,512);
    const canvas=document.createElement("canvas");
    canvas.width=canvas.height=out;
    canvas.getContext("2d").drawImage(source,sx,sy,side,side,0,0,out,out);
    source.close();
    return await new Promise(done=>canvas.toBlob(b=>done(b||blob),"image/jpeg",0.9));
  } catch { return blob; }
}
function applyPortrait(node,hash) {
  node.dataset.photo=hash || "";
  if(!hash)return;
  const current=session;
  let entry=portraits.get(hash);
  if(!entry) {
    entry={};portraits.set(hash,entry);
    entry.promise=fetch("api/portrait?"+new URLSearchParams({id:hash}),{headers:apiHeaders,cache:"no-store",redirect:"error"})
      .then(async res=>{
        if(!res.ok)throw Error();
        const blob=await cropApplePortrait(await res.blob(),res.headers.get("X-Portrait-Crop"));
        if(session!==current || portraits.get(hash)!==entry)return;
        entry.url=URL.createObjectURL(blob);
        const img=new Image();img.alt="";img.src=entry.url;
        await img.decode();
        entry.img=img;
        return entry.url;
      }).catch(()=>{
        if(entry.url)URL.revokeObjectURL(entry.url);
        if(portraits.get(hash)===entry)portraits.delete(hash);
      });
  }
  // A decoded photo replaces the placeholder before the next paint, so re-rendered lists don't flash.
  const show=()=>{
    if(!entry.img || session!==current || node.dataset.photo!==hash)return;
    node.classList.remove("illustrated", "group-avatar", "silhouette");
    node.replaceChildren(entry.img.cloneNode());
  };
  if(entry.img){show();return;}
  entry.promise.then(()=>{ if(node.isConnected)show(); });
}
const avatarArt = ["fox", "cat-face", "rabbit-face", "star-struck", "unicorn", "panda", "koala", "smiling-face-with-sunglasses", "bear"];
const portraitOptions = ["curly-hair", "beard", "red-hair", "astronaut", "crown", "silver-hair", ...avatarArt];
function illustrate(node, id) {
  node.classList.remove("silhouette");
  node.classList.add("illustrated", "art-" + id);
  const img = new Image();
  img.src = "portraits/" + id + ".png";
  img.alt = "";
  img.draggable = false;
  node.replaceChildren(img);
}
function automaticArt(identity) {
  let hash = 2166136261;
  for (const char of identity) hash = Math.imul(hash ^ char.codePointAt(0), 16777619);
  return avatarArt[(hash >>> 0) % avatarArt.length];
}
function fillAvatar(node,chat){
  node.dataset.photo="";
  const name=clean(chat.name).trim(), words=name.split(/\s+/);
  node.textContent=(words.length>1?words[0][0]+words.at(-1)[0]:name[0] || "•").toUpperCase();
  const hue=Array.from(name).reduce((n,c)=>(n+c.codePointAt(0))%6,0);
  node.className="avatar tint-"+hue;
  if (/^[+0-9(]/.test(name)) { node.textContent=""; node.classList.add("silhouette"); }
  const choice = chat.portraitChoice;
  if (choice === "initials") return;
  if (portraitOptions.includes(choice)) { illustrate(node, choice); return; }
  if (chat.members?.length>1) {
    node.textContent="";
    node.className="avatar group-avatar";
    for(let i=0;i<Math.min(chat.members.length,3);i++){
      const tile=element("span","mini-avatar");
      illustrate(tile, automaticArt(chat.members[i]));
      node.append(tile);
      if (chat.photos?.[i]) applyPortrait(tile, chat.photos[i]);
    }
  } else illustrate(node, automaticArt(chat.id || name));
  const photo = choice || chat.groupPhoto || (chat.members?.length > 1 ? null : chat.photos?.[0]);
  if (photo) applyPortrait(node, photo);
}
function listDate(t){
  const date=new Date(t),today=new Date();
  if (date.toDateString() === today.toDateString()) return date.toLocaleTimeString([], {hour:"numeric",minute:"2-digit"});
  const days = Math.round((today.setHours(0,0,0,0) - date.setHours(0,0,0,0)) / 86400000);
  if (days === 1) return "Yesterday";
  if (days > 1 && days < 7) return date.toLocaleDateString([], {weekday:"long"});
  return date.toLocaleDateString([],{month:"short",day:"numeric",...(today.getFullYear() !== date.getFullYear() && {year:"numeric"})});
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
  $("reply-preview").textContent=effectFor(row?.effect)?.name==="Invisible Ink" && !revealedInk.has(inkKey(row)) ? "Invisible ink" : row?.text || "";
}
$("clear-reply").onclick=()=>{if(active)replyTargets.delete(active.id);renderReply();$("draft").focus();};
$("empty-compose").onclick=()=>$("new-chat").click();
function renderMembers(){
  $("pin-chat").textContent = active.pinned ? "Unpin conversation" : "Pin conversation";
  $("pin-chat").setAttribute("aria-pressed", String(!!active.pinned));
  const members=active.members || [active.id];
  $("detail-name").textContent=active.name;
  $("rename-group").hidden = members.length < 2;
  fillAvatar($("detail-avatar"),active);
  $("members-title").textContent=members.length>1 ? members.length+" people" : "iMessage address";
  $("members").replaceChildren(...members.map((m,i)=>{
    const name=active.memberNames?.[i] || clean(m);
    const item=element("li","member"), avatar=element("span"), text=element("span","member-text");
    avatar.setAttribute("aria-hidden","true");
    fillAvatar(avatar,{id:m,name,photos:[active.photos?.[i]]});
    text.append(element("strong","",name));
    if(active.memberNames?.[i] && active.memberNames[i]!==clean(m))text.append(element("span","member-handle",clean(m)));
    if (members.length === 1) {
      item.classList.add("direct-address");
      item.append(element("span","member-text",clean(m)));
    } else item.append(avatar,text);
    const edit = element("button","link","Edit");
    edit.setAttribute("aria-label","Edit name for "+name);
    edit.onclick = () => editContactName(m,i);
    item.append(edit);
    return item;
  }));
}
function editContactName(address, index) {
  const dialog = $("contact-editor"), field = $("contact-name");
  const name = active.localNames?.[index] || active.memberNames?.[index];
  field.value = name && clean(address) !== name ? name.replace(/^Maybe: /,"") : "";
  dialog.dataset.address = address;
  $("contact-address").textContent = clean(address);
  $("contact-error").textContent = "";
  dialog.showModal();
  field.select();
}
$("contact-editor").onclose = () => {
  $("contact-name").value = $("contact-address").textContent = "";
  delete $("contact-editor").dataset.address;
};
$("contact-form").onsubmit = async event => {
  event.preventDefault();
  const dialog = $("contact-editor"), chat = active, current = session;
  const address = dialog.dataset.address, name = $("contact-name").value.trim();
  if (!chat || $("contact-save").disabled) return;
  $("contact-save").disabled = true;
  try {
    await request("api/contact-name?"+new URLSearchParams({chat:chat.id}), {
      method:"POST",body:JSON.stringify({address,name})
    });
    if (session !== current || active !== chat) return;
    if (dialog.dataset.address === address) dialog.close();
    await loadChats(chatOffset, true);
  } catch (error) {
    if (dialog.open && dialog.dataset.address === address) $("contact-error").textContent = error.message;
    else if (session === current) status(error.message);
  } finally { $("contact-save").disabled = false; }
};
$("pin-chat").onclick = () => togglePin(active,$("pin-chat"));

$("rename-group").onclick = () => {
  $("group-name").value = active.group_name || "";
  $("group-name-error").textContent = "";
  $("group-name-form").hidden = false;
  $("group-name").focus();
  $("group-name").select();
};
$("cancel-group-name").onclick = () => {
  $("group-name-form").hidden = true;
  $("rename-group").focus();
};
$("group-name-form").onsubmit = async event => {
  event.preventDefault();
  const chat = active, current = session, button = $("save-group-name");
  if (!chat || button.disabled) return;
  button.disabled = true;
  $("group-name-error").textContent = "";
  try {
    const result = await request("api/group-name?" + new URLSearchParams({chat:chat.id}),
      {method:"POST", body:JSON.stringify({name:$("group-name").value})});
    if (session !== current || active?.id !== chat.id) return;
    active.group_name = result.group_name;
    active.name = result.group_name || (active.memberNames || active.members).map(clean).join(", ");
    $("title").textContent = active.name;
    $("group-name-form").hidden = true;
    renderMembers();
    await loadChats(chatOffset, true);
  } catch (error) {
    if (session === current && active?.id === chat.id) $("group-name-error").textContent = error.message;
  } finally { button.disabled = false; }
};

let portraitChat, portraitSaving = false;
$("edit-portrait").onclick = () => {
  portraitChat = active;
  const grid = $("portrait-grid");
  grid.replaceChildren();
  for (const art of portraitOptions) {
    const button = element("button", "portrait-option");
    const name = art.replaceAll("-", " ");
    button.setAttribute("aria-label", name[0].toUpperCase() + name.slice(1));
    button.setAttribute("aria-pressed", String(portraitChat.portraitChoice === art));
    illustrate(button, art);
    button.onclick = () => savePortrait({choice:art});
    grid.append(button);
  }
  $("portrait-initials").setAttribute("aria-pressed", String(portraitChat.portraitChoice === "initials"));
  $("portrait-auto").setAttribute("aria-pressed", String(!portraitChat.portraitChoice));
  $("portrait-error").textContent = "";
  $("portrait-sheet").showModal();
};
$("portrait-auto").onclick = () => savePortrait({choice:"automatic"});
$("portrait-initials").onclick = () => savePortrait({choice:"initials"});
$("portrait-upload").onclick = () => $("portrait-file").click();
$("portrait-file").onchange = () => {
  const file = $("portrait-file").files[0];
  $("portrait-file").value = "";
  if (file) savePortrait(file);
};
async function cropPortrait(file) {
  if (file.size > 25 * 1024 * 1024) throw Error("Choose a photo under 25 MB.");
  const image = new Image();
  const url = URL.createObjectURL(file);
  try {
    image.src = url;
    await image.decode();
    const size = Math.min(image.naturalWidth, image.naturalHeight);
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = 384;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#fff";
    ctx.fillRect(0,0,384,384);
    ctx.drawImage(image,(image.naturalWidth-size)/2,(image.naturalHeight-size)/2,size,size,0,0,384,384);
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/jpeg", .90));
    if (blob) return blob;
    throw Error();
  } catch {
    throw Error("This browser could not open the photo. Choose a JPEG, PNG or WebP.");
  } finally {
    URL.revokeObjectURL(url);
  }
}
async function savePortrait(value) {
  if (portraitSaving || !session || !portraitChat) return;
  const chat = portraitChat, current = session;
  portraitSaving = true;
  const controls = $("portrait-controls");
  controls.disabled = true;
  $("portrait-error").textContent = "";
  try {
    const body = value instanceof File ? await cropPortrait(value) : JSON.stringify(value);
    if (session !== current || !$("portrait-sheet").open || chat !== portraitChat) return;
    const result = await request("api/portrait?" + new URLSearchParams({chat:chat.id}), {method:"POST",body});
    if (current !== session) return;
    chat.portraitChoice = result.portraitChoice;
    if (active?.id === chat.id) {
      active.portraitChoice = result.portraitChoice;
      fillAvatar($("thread-avatar"), active);
      renderMembers();
    }
    $("portrait-sheet").close();
    await loadChats(chatOffset);
    renderChats();
  } catch (e) {
    if (session === current) $("portrait-error").textContent = e.message;
  } finally {
    controls.disabled = false;
    portraitSaving = false;
  }
}
$("portrait-sheet").onclose = () => { portraitChat = null; };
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
$("details").onclose=()=>{ $("detail-avatar").replaceChildren(); $("group-name-form").hidden = true; };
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
  session.syncApproval = s.phase === "approval";
  $("mode").textContent = session.syncApproval ? "iCloud approval needed" : "";
  const date=s.last ? dates.format(new Date(s.last)) : "";
  const library = s.library;
  $("sync-library").textContent = library ? [
    [library.conversations,"conversation"],[library.messages,"message"],[library.attachments,"attachment reference"]
  ].map(([value,label]) => value.toLocaleString()+" "+label+(value===1?"":"s")).join(" · ") : "";
  $("sync-library").hidden = !library;
  $("unmatched-open").hidden = !s.unmatched;
  $("unmatched-count").textContent = s.unmatched ? s.unmatched.toLocaleString()+" ›" : "";
  const progress=s.processed?" · "+s.processed.toLocaleString()+" records":"";
  const issueLabels = {conversation:"messages without a matching conversation", messageBody:"message bodies unavailable", groupPhoto:"group photos unavailable"};
  const displayIssues = reasons => Object.entries(reasons || {}).map(([reason, n]) => n.toLocaleString()+" "+(issueLabels[reason] || reason)).join(", ");
  const issues = displayIssues(s.skipReasons), previous = displayIssues(s.lastHistoryCheck?.issues);
  $("sync-status").textContent=(s.running?s.phase+progress:s.phase==="approval"?"Approval required":date?"Last synced "+date:"Sync conversations, contacts, and attachments from iCloud.")+
    (s.detail && !(s.phase==="approval" && s.detail.startsWith("Approve encrypted history with"))?" "+s.detail:"")+
    (issues?" · "+issues:s.skipped?" "+s.skipped+" records skipped.":previous?" · Last full check found "+previous+".":"");
  $("sync-now").hidden=s.phase==="approval";
  $("sync-now").disabled=!!s.running || syncRequest;
  $("sync-recheck").hidden = !s.last || s.phase === "approval";
  $("sync-recheck").disabled = !!s.running || syncRequest;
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
const localHost = ["127.0.0.1", "localhost", "[::1]"].includes(location.hostname);
$("local-setup").hidden = $("tailscale-url").hidden = !localHost;
$("remote-setup").hidden = localHost;
$("device-value").textContent = localHost
  ? "tailscale serve --bg http://127.0.0.1:" + (location.port || (location.protocol === "https:" ? "443" : "80"))
  : location.origin;
if (!localHost) $("copy-device").textContent = "Copy Address";
$("copy-device").onclick = async () => {
  try {
    await navigator.clipboard.writeText($("device-value").textContent);
    $("device-status").textContent = "Copied";
  } catch {
    $("device-status").textContent = "Select and copy the text above.";
  }
};
$("connect-device").ontoggle = () => { $("device-status").textContent = ""; };
$("settings-button").onclick=()=>{
  notificationSettings();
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
$("sync-recheck").onclick=()=>sync({recheck:true});
$("trust").onsubmit=e=>{e.preventDefault();sync({device:Number($("device").value),passcode:$("passcode").value});};

async function showOriginal(id, part, query) {
  const chat = active;
  const jump = historyJump = Symbol();
  const find = () => {
    const nodes = Array.from($("messages").children).filter(node => node.dataset.messageId === id);
    if (part != null) return nodes.find(node => node.dataset.part === part) || nodes[0];
    if (query) {
      const matched = nodes.find(node => matchText(node.querySelector(".bubble")?.textContent || "", query));
      if (matched) return matched;
    }
    return nodes[0];
  };
  try {
    let original = find();
    if (!original) {
      const page = await request("api/locate?" + new URLSearchParams({chat:chat.id, id}));
      if (active !== chat || historyJump !== jump) return;
      await loadHistory(page.offset, true, false);
      if (active !== chat || historyJump !== jump) return;
      original = find();
    }
    if (!original) throw Error("Message unavailable.");
    original.scrollIntoView({block:"center", behavior:"instant"});
    original.classList.add("highlight");
    setTimeout(() => original.classList.remove("highlight"), 1600);
  } catch {
    if (active === chat && historyJump === jump) status("The original message is unavailable in this inbox.");
  } finally {
    if (historyJump === jump) historyJump = null;
  }
}

$("read-receipts").onchange=async e=>{
  const box=e.currentTarget;box.disabled=true;
  try {session.readReceipts=(await request("api/read-receipts",{method:"POST",body:JSON.stringify({on:box.checked})})).on;}
  catch(error){box.checked=!!session?.readReceipts;status(error.message);}finally{box.disabled=false;}
};
