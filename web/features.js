"use strict";

let onlineGifs = true;
let editingPins = false,
  mediaKind,
  libraryPage = 0,
  searchTimer,
  libraryVersion = 0;
const libraryURLs = new Set();
function editPins(enabled) {
  editingPins = enabled;
  $("manage-pins").textContent = enabled ? "Done" : "Edit Pins";
  $("manage-pins").setAttribute("aria-pressed", String(enabled));
  renderChats();
}
$("manage-pins").onclick = () => editPins(!editingPins);

const emojiGroups = [
  ["😀", "grin"],
  ["😂", "laugh"],
  ["🥹", "happy tears"],
  ["😍", "love eyes"],
  ["🥰", "love"],
  ["😎", "cool"],
  ["🤔", "thinking"],
  ["😭", "cry"],
  ["😴", "sleep"],
  ["🥳", "party"],
  ["😮", "surprise"],
  ["🙃", "upside down"],
  ["🤩", "star"],
  ["😅", "sweat"],
  ["🤗", "hug"],
  ["🫶", "heart hands"],
  ["👍", "thumbs up"],
  ["👏", "clap"],
  ["🙌", "hooray"],
  ["✌️", "peace"],
  ["👋", "wave"],
  ["❤️", "heart"],
  ["💙", "blue heart"],
  ["✨", "sparkles"],
  ["💯", "hundred"],
  ["🎉", "party popper"],
  ["🔥", "fire"],
  ["🌈", "rainbow"],
  ["🐶", "dog"],
  ["🐱", "cat"],
  ["🌻", "flower"],
  ["🎂", "cake"],
];
function clearLibrary() {
  libraryVersion++;
  clearTimeout(searchTimer);
  libraryObserver.disconnect();
  for (const url of libraryURLs) URL.revokeObjectURL(url);
  libraryURLs.clear();
  $("library-grid").replaceChildren();
}
function pickFile(accept, kind) {
  picker.value = "";
  picker.accept = accept;
  picker.dataset.kind = kind || "";
  picker.click();
}
function runComposeAction(action) {
  if (action === "effect") openEffects();
  else if (action === "voice") openVoice();
  else if (action === "file") pickFile("", null);
  else openLibrary(action);
}
$("emojis").onclick = () => openLibrary("emoji");
function openLibrary(kind) {
  if (!active) return;
  mediaKind = kind;
  libraryPage = 0;
  onlineGifs = true;
  $("gif-sources").hidden = kind !== "gif";
  setGifSource();
  $("library-title").textContent = { gif: "#images", sticker: "Stickers", photos: "Photos", emoji: "Emoji" }[
    kind
  ];
  $("library-search").value = "";
  $("library-import").hidden = kind === "emoji";
  $("library-import").textContent =
    kind === "gif" ? "Choose GIF…" : kind === "sticker" ? "Import sticker…" : "Choose photo or video…";
  $("library-sheet").showModal();
  refreshLibrary();
}
$("library-sheet").onclose = () => {
  clearLibrary();
  $("library-search").value = "";
};
function setGifSource() {
  $("gif-online").setAttribute("aria-pressed", String(onlineGifs));
  $("gif-shared").setAttribute("aria-pressed", String(!onlineGifs));
  $("library-search").placeholder = mediaKind === "gif" && onlineGifs ? "Search Wikimedia Commons" : "Search";
}
$("gif-online").onclick = () => {
  onlineGifs = true;
  setGifSource();
  refreshLibrary();
  $("library-search").focus();
};
$("gif-shared").onclick = () => {
  onlineGifs = false;
  setGifSource();
  refreshLibrary();
  $("library-search").focus();
};
$("library-search").oninput = () => {
  clearTimeout(searchTimer);
  libraryVersion++;
  searchTimer = setTimeout(() => refreshLibrary(), mediaKind === "gif" && onlineGifs ? 500 : 160);
};
$("library-more").onclick = () => refreshLibrary(true);
$("library-import").onclick = () => {
  $("library-sheet").close();
  pickFile(
    mediaKind === "sticker"
      ? "image/png,image/webp,image/gif,image/jpeg"
      : mediaKind === "gif"
        ? "image/gif"
        : "image/*,video/*",
    mediaKind === "sticker" ? "sticker" : null,
  );
};
function emojiSticker(icon, name) {
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 224;
  const ctx = canvas.getContext("2d");
  ctx.font = "164px system-ui";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(icon, 112, 118, 212);
  const chat = active;
  canvas.toBlob((blob) => {
    if (!blob || active !== chat || !$("library-sheet").open) return;
    $("library-sheet").close();
    queueFile(new File([blob], name + ".png", { type: "image/png" }), "sticker");
  }, "image/png");
}
async function refreshLibrary(append = false) {
  const grid = $("library-grid"),
    term = $("library-search").value.trim();
  if (!append) {
    clearLibrary();
    libraryPage = 0;
  }
  const version = libraryVersion,
    kind = mediaKind;
  $("library-notice").textContent = "";
  $("library-more").hidden = true;
  if (!append && (kind === "emoji" || kind === "sticker")) {
    for (const [icon, name] of emojiGroups.filter(
      ([icon, name]) => icon === term || name.includes(term.toLowerCase()),
    )) {
      const button = element("button", "emoji-tile", icon);
      button.setAttribute("aria-label", name);
      button.onclick = () => {
        if (kind === "sticker") emojiSticker(icon, name);
        else {
          const draft = $("draft");
          draft.setRangeText(icon, draft.selectionStart, draft.selectionEnd, "end");
          draft.dispatchEvent(new Event("input"));
          $("library-sheet").close();
          draft.focus();
        }
      };
      grid.append(button);
    }
    if (kind === "emoji") return;
  }
  try {
    const online = kind === "gif" && onlineGifs;
    if (online && !term) {
      $("library-notice").textContent = "Search for an animated GIF.";
      return;
    }
    const result = await request(
      (online ? "api/gifs?" : "api/library?") +
        new URLSearchParams({ kind: kind === "photos" ? "photo" : kind, q: term, offset: libraryPage }),
    );
    const rows = online ? result.rows : result;
    if (version !== libraryVersion || !$("library-sheet").open) return;
    libraryPage = online ? result.next : libraryPage + rows.length;
    $("library-more").hidden = online ? result.next == null : rows.length < 30;
    for (const file of rows) {
      const button = element("button", "library-item", file.name || "Attachment");
      button.title = file.name;
      if (file.source) {
        const cell = element("div", "gif-result"),
          credit = element("a", "gif-credit", "Source");
        credit.href = file.source;
        credit.target = "_blank";
        credit.rel = "noopener noreferrer";
        credit.setAttribute("aria-label", "Source and license for " + file.name);
        cell.append(button, credit);
        grid.append(cell);
      } else grid.append(button);
      button.onclick = async () => {
        const chat = active;
        button.disabled = true;
        try {
          const res = await attachmentResponse(file, false);
          const blob = await res.blob();
          if (active !== chat || !$("library-sheet").open || version !== libraryVersion) return;
          const mimetype =
            file.mime ||
            (/\.gif$/i.test(file.name)
              ? "image/gif"
              : /\.png$/i.test(file.name)
                ? "image/png"
                : /\.jpe?g$/i.test(file.name)
                  ? "image/jpeg"
                  : blob.type);
          if (blob.size > 50 * 1024 * 1024) throw Error("Maximum file size is 50 MB.");
          $("library-sheet").close();
          queueFile(
            new File([blob], file.name || "Image", { type: mimetype }),
            kind === "sticker" ? "sticker" : null,
          );
        } catch (error) {
          $("library-notice").textContent = error.message;
        } finally {
          button.disabled = false;
        }
      };
      // Only fetch a thumbnail when its tile is near the scroll viewport.
      libraryObserver.observe(button);
      tileFiles.set(button, { file, version });
    }
    if (!grid.childElementCount)
      $("library-notice").textContent = term ? "No matching images." : "Your shared media will appear here.";
  } catch (e) {
    if (version === libraryVersion) $("library-notice").textContent = e.message;
  }
}
const tileFiles = new WeakMap();
const libraryObserver = new IntersectionObserver(
  (entries) => {
    for (const { target, isIntersecting } of entries) {
      if (!target.isConnected) {
        libraryObserver.unobserve(target);
        continue;
      }
      if (!isIntersecting) continue;
      libraryObserver.unobserve(target);
      const item = tileFiles.get(target);
      if (!item) continue;
      (async () => {
        const blob = await (await attachmentResponse(item.file, true)).blob();
        if (!target.isConnected || item.version !== libraryVersion || !$("library-sheet").open) return;
        const url = URL.createObjectURL(blob);
        libraryURLs.add(url);
        const img = new Image();
        img.alt = item.file.name;
        img.src = url;
        target.replaceChildren(img);
      })().catch(() => {});
    }
  },
  { root: $("library-sheet"), rootMargin: "40px" },
);
let recorder = null,
  voiceStream = null,
  voiceFile = null,
  voiceURL,
  recordEpoch = 0,
  voiceTimer;
function disposeVoice() {
  ++recordEpoch;
  clearTimeout(voiceTimer);
  if (recorder?.state === "recording") recorder.stop();
  voiceStream?.getTracks().forEach((t) => t.stop());
  recorder = voiceStream = voiceFile = null;
  if (voiceURL) URL.revokeObjectURL(voiceURL);
  voiceURL = null;
  $("voice-preview").removeAttribute("src");
  $("voice-preview").load();
  $("voice-preview").hidden = true;
}
function openVoice() {
  disposeVoice();
  $("voice-use").disabled = true;
  $("voice-record").disabled = false;
  $("voice-record").textContent = "Record";
  $("voice-status").textContent = "Record a voice message, then listen before sending.";
  $("voice-sheet").showModal();
}
$("mic").onclick = openVoice;
$("voice-record").onclick = async () => {
  if (recorder?.state === "recording") {
    recorder.stop();
    return;
  }
  disposeVoice();
  const epoch = recordEpoch;
  $("voice-use").disabled = true;
  $("voice-record").disabled = true;
  try {
    if (!navigator.mediaDevices?.getUserMedia || !globalThis.MediaRecorder)
      throw Error("This browser does not support audio recording.");
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    if (epoch !== recordEpoch || !$("voice-sheet").open) {
      stream.getTracks().forEach((t) => t.stop());
      return;
    }
    voiceStream = stream;
    const type = ["audio/mp4", "audio/webm;codecs=opus", "audio/ogg;codecs=opus"].find(
      MediaRecorder.isTypeSupported,
    );
    if (!type) throw Error("This browser has no compatible recording format.");
    const rec = new MediaRecorder(stream, { mimeType: type }),
      chunks = [];
    recorder = rec;
    rec.ondataavailable = (e) => {
      if (e.data.size) chunks.push(e.data);
    };
    rec.onstop = () => {
      stream.getTracks().forEach((t) => t.stop());
      if (epoch !== recordEpoch) return;
      clearTimeout(voiceTimer);
      const ext = type.includes("mp4") ? "m4a" : type.includes("ogg") ? "ogg" : "webm";
      voiceFile = new File(chunks, "Audio Message." + ext, { type: type.split(";")[0] });
      voiceURL = URL.createObjectURL(voiceFile);
      $("voice-preview").src = voiceURL;
      $("voice-preview").hidden = false;
      $("voice-use").disabled = !voiceFile.size;
      $("voice-record").textContent = "Record again";
      $("voice-status").textContent = "";
    };
    rec.start(500);
    voiceTimer = setTimeout(() => {
      if (rec.state === "recording") rec.stop();
    }, 600000);
    $("voice-status").textContent = "Recording…";
    $("voice-record").textContent = "Stop";
  } catch (e) {
    if (epoch !== recordEpoch) return;
    disposeVoice();
    $("voice-status").textContent =
      e.name === "NotAllowedError"
        ? "Microphone access was denied. Allow microphone access to record."
        : e.message;
  } finally {
    if (epoch === recordEpoch || !recorder) $("voice-record").disabled = false;
  }
};
$("voice-sheet").onclose = disposeVoice;
$("voice-use").onclick = () => {
  const file = voiceFile;
  if (!file) return;
  $("voice-sheet").close();
  queueFile(file, "voice");
};

let actionRow,
  actionChat,
  actionPending = false,
  threadRoot,
  threadChat,
  threadOffset;
function decorateMessage(row, li, bubble) {
  messageEffect(row, li, bubble);
  if (row.withdrawn) {
    bubble.classList.add("withdrawn");
    return;
  }
  const more = element("button", "message-more", "•••");
  more.setAttribute("aria-label", "Message actions");
  more.onclick = () => openMessageActions(row);
  li.querySelector(".bubble-line").append(more);
  bubble.oncontextmenu = (e) => {
    e.preventDefault();
    openMessageActions(row);
  };
  if (row.reactions?.length) {
    const counts = new Map();
    for (const { icon } of row.reactions) counts.set(icon, (counts.get(icon) || 0) + 1);
    const reactions = element(
      "button",
      "reaction-badge",
      [...counts].map(([icon, n]) => icon + (n > 1 ? " " + n : "")).join(" "),
    );
    reactions.setAttribute("aria-label", "Tapbacks " + reactions.textContent);
    reactions.onclick = () => openMessageActions(row);
    li.querySelector(".bubble-line").append(reactions);
    li.classList.add("reacted");
  }
  if (row.edited) li.append(element("span", "meta", "Edited"));
  if (row.replyCount > 0) {
    const button = element(
      "button",
      "message-link",
      row.replyCount + (row.replyCount === 1 ? " Reply" : " Replies"),
    );
    button.onclick = () => openThread(row);
    li.append(button);
  }
}
function openMessageActions(row) {
  if (actionPending) return;
  actionRow = row;
  actionChat = active;
  $("action-text").textContent = effectFor(row.effect)?.name === "Invisible Ink" ? "Invisible ink" : row.text;
  $("action-error").textContent = "";
  $("edit-fields").hidden = true;
  $("tapbacks").replaceChildren(
    ...["❤️", "👍", "👎", "😂", "‼️", "❓"].map((icon) => {
      const me = cleanHandles(),
        on = row.reactions?.some((r) => me.includes(r.sender) && r.icon === icon);
      const b = element("button", "", icon);
      b.setAttribute("aria-pressed", String(!!on));
      b.setAttribute("aria-label", (on ? "Remove " : "Add ") + icon);
      b.onclick = () => submitAction({ action: "react", icon, enabled: !on });
      return b;
    }),
  );
  const actions = $("message-actions");
  actions.replaceChildren();
  function add(name, fn) {
    const b = element("button", "", name);
    b.onclick = fn;
    actions.append(b);
  }
  add("Reply", () => {
    replyTargets.set(active.id, row);
    renderReply();
    $("message-sheet").close();
    $("draft").focus();
  });
  if (row.parent || row.replyCount)
    add("View thread", () => {
      $("message-sheet").close();
      openThread(row);
    });
  const age = Date.now() - row.time;
  if (row.mine && !["sending", "failed", "unconfirmed"].includes(row.status)) {
    if (age < 900000 && !row.files?.length && (row.edits || 0) < 5)
      add("Edit", () => {
        $("edit-fields").hidden = false;
        $("edit-body").value = row.text;
        $("edit-body").focus();
      });
    if (age < 120000)
      add("Undo Send", () => {
        if (confirm("Unsend this message for everyone?")) submitAction({ action: "unsend" });
      });
  }
  $("message-sheet").showModal();
}
function cleanHandles() {
  return session?.handles || [];
}
async function submitAction(data) {
  if (actionPending || active !== actionChat) return;
  actionPending = true;
  const chat = actionChat;
  try {
    await request("api/action?" + new URLSearchParams({ chat: chat.id }), {
      method: "POST",
      body: JSON.stringify({ id: actionRow.id, ...data }),
    });
    $("message-sheet").close();
    if (active === chat) await loadHistory();
  } catch (e) {
    $("action-error").textContent = e.message;
  } finally {
    actionPending = false;
  }
}
$("edit-save").onclick = () => submitAction({ action: "edit", text: $("edit-body").value });
async function openThread(row) {
  threadRoot = row.parent || row.id;
  threadChat = active;
  threadOffset = 0;
  $("thread-reply").disabled = true;
  $("thread-rows").replaceChildren();
  $("thread-more").hidden = true;
  $("thread-sheet").showModal();
  await moreReplies();
}
async function moreReplies() {
  const root = threadRoot,
    chat = threadChat,
    button = $("thread-more");
  button.disabled = true;
  try {
    const rows = await request(
      "api/thread?" + new URLSearchParams({ chat: chat.id, root, offset: threadOffset }),
    );
    if (root !== threadRoot || chat !== active || !$("thread-sheet").open) return;
    for (const row of rows) {
      const li = element("li", row.mine ? "mine" : "");
      li.dataset.messageId = row.id;
      li.append(
        element("small", "", row.mine ? "You" : clean(row.sender)),
        element(
          "div",
          "bubble",
          effectFor(row.effect)?.name === "Invisible Ink" ? "Invisible ink" : row.text,
        ),
      );
      $("thread-rows").append(li);
    }
    threadOffset += rows.length;
    $("thread-reply").disabled = !threadOffset;
    button.hidden = rows.length < 50;
    if (!threadOffset) $("thread-rows").append(element("li", "empty", "Original message unavailable."));
  } catch (e) {
    status(e.message);
  } finally {
    button.disabled = false;
  }
}
$("thread-more").onclick = moreReplies;
$("thread-reply").onclick = () => {
  if (!active || !threadRoot) return;
  replyTargets.set(active.id, {
    id: $("thread-rows").firstElementChild.dataset.messageId,
    text: $("thread-rows").querySelector(".bubble")?.textContent || "Earlier message",
  });
  renderReply();
  $("thread-sheet").close();
  $("draft").focus();
};
function resetFeatures() {
  for (const id of ["effect-picker", "message-sheet", "thread-sheet", "library-sheet", "voice-sheet"])
    $(id).close();
  editingPins = false;
  $("manage-pins").textContent = "Edit Pins";
  $("manage-pins").setAttribute("aria-pressed", "false");
  clearLibrary();
  disposeVoice();
  stopEffects();
  draftEffects.clear();
  playedEffects.clear();
  revealedInk.clear();
  showDraftEffect();
  actionRow = actionChat = threadChat = threadRoot = null;
  for (const id of ["thread-rows", "action-text", "effect-sample"]) if ($(id)) $(id).replaceChildren();
  $("edit-body").value = "";
}

let currentCall = null,
  callTarget = null,
  callPending = false;
function resetCall() {
  currentCall = callTarget = null;
  $("call-sheet").close();
  $("video-call").hidden = true;
  $("call-label").textContent = $("call-error").textContent = "";
  $("call-actions").replaceChildren();
  $("call-guests").replaceChildren();
}
function updateCall(call) {
  if (JSON.stringify(currentCall) === JSON.stringify(call || null)) return;
  const prompt =
    call &&
    ((call.phase === "incoming" && currentCall?.id !== call.id) ||
      call.guests?.length > (currentCall?.guests?.length || 0));
  const ended = currentCall && !call;
  currentCall = call || null;
  if (ended) {
    $("call-sheet").close();
    status("FaceTime call ended.");
  } else if (prompt || $("call-sheet").open) {
    renderCall();
    if (prompt && !$("call-sheet").open) $("call-sheet").showModal();
  }
}
async function callAction(action, guest) {
  if (callPending) return;
  const chat = callTarget,
    current = session;
  callPending = true;
  renderCall();
  $("call-error").textContent = "";
  try {
    const result = await request("api/call?" + new URLSearchParams({ chat: chat?.id || "" }), {
      method: "POST",
      body: JSON.stringify({ action, id: currentCall?.id, guest }),
    });
    if (session === current) updateCall(result.call);
  } catch (e) {
    if (session === current) $("call-error").textContent = e.message;
  } finally {
    callPending = false;
    if (session === current) renderCall();
  }
}
function renderCall() {
  const call = currentCall,
    name = call?.name || callTarget?.name || "";
  $("call-label").textContent =
    (call
      ? {
          incoming: "Incoming FaceTime call from ",
          ringing: "Calling ",
          joining: "Joining ",
          connected: "FaceTime with ",
        }[call.phase] || "FaceTime with "
      : "Start a FaceTime call with ") +
    name +
    (call ? "" : "?");
  const actions = $("call-actions"),
    guests = $("call-guests");
  actions.replaceChildren();
  guests.replaceChildren();
  function button(parent, label, fn, primary = false) {
    const b = element("button", primary ? "primary" : "", label);
    b.disabled = callPending;
    b.onclick = fn;
    parent.append(b);
  }
  if (!call) {
    button(actions, "Cancel", () => $("call-sheet").close());
    button(actions, "Call", () => callAction("start"), true);
    return;
  }
  button(actions, call.phase === "incoming" ? "Decline" : "End call", () => callAction("end"));
  if (call.phase === "incoming") button(actions, "Answer", () => callAction("accept"), true);
  if (call.link) {
    const u = new URL(call.link);
    if (u.origin === "https://facetime.apple.com" && u.pathname === "/join") {
      const a = element("a", "link", "Join in FaceTime");
      a.target = "_blank";
      a.rel = "noopener noreferrer";
      a.href = u.href;
      actions.append(a);
    }
  }
  for (const guest of call.guests || []) {
    const div = element("div", "call-guest");
    div.append(element("span", "", guest.name + " wants to join"));
    button(div, "Deny", () => callAction("deny", guest.id));
    button(div, "Admit", () => callAction("admit", guest.id), true);
    guests.append(div);
  }
}
$("video-call").onclick = () => {
  callTarget = active;
  $("call-error").textContent = "";
  renderCall();
  $("call-sheet").showModal();
};
