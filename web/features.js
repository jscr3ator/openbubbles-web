"use strict";

let onlineGifs = true, sharedKind = "photo";
let editingPins = false,
  mediaKind,
  libraryPage = 0,
  searchTimer,
  libraryVersion = 0;
const libraryURLs = new Set(), pendingTiles = new Set();
let loadingTiles = 0, libraryController = new AbortController();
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
  libraryController.abort();
  libraryController = new AbortController();
  pendingTiles.clear();
  if (viewerItem && libraryURLs.has(viewerItem.url)) $("media-viewer").close();
  for (const url of libraryURLs) URL.revokeObjectURL(url);
  libraryURLs.clear();
  $("library-grid").replaceChildren();
  releaseMedia(true);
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
$("shared-photos").onclick = () => openLibrary("shared");
function openLibrary(kind) {
  if (!active) return;
  mediaKind = kind;
  libraryPage = 0;
  onlineGifs = true;
  sharedKind = "photo";
  $("shared-kinds").hidden = kind !== "shared";
  $("gif-sources").hidden = kind !== "gif";
  setGifSource();
  $("library-title").textContent = { gif: "#images", sticker: "Stickers", photos: "Photos", shared: "Shared Attachments", emoji: "Emoji", tapback: "Emoji Tapback" }[
    kind
  ];
  $("library-search").value = "";
  $("library-import").hidden = ["emoji", "tapback", "shared"].includes(kind);
  $("library-file").hidden = kind !== "photos";
  if (kind === "tapback") $("library-search").placeholder = "Search or paste an emoji";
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
for (const button of $("shared-kinds").querySelectorAll("button")) {
  button.onclick = () => {
    if (button.dataset.kind === sharedKind) return;
    sharedKind = button.dataset.kind;
    refreshLibrary();
  };
}
$("library-search").oninput = () => {
  clearTimeout(searchTimer);
  libraryVersion++;
  searchTimer = setTimeout(() => refreshLibrary(), mediaKind === "gif" && onlineGifs ? 500 : 160);
};
$("library-more").onclick = () => refreshLibrary(true);
$("library-file").onclick = () => {
  $("library-sheet").close();
  pickFile("", null);
};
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
  const sharedList = kind === "shared" && sharedKind !== "photo";
  grid.classList.toggle("shared-files", sharedList);
  for (const option of $("shared-kinds").children)
    option.setAttribute("aria-pressed", String(option.dataset.kind === sharedKind));
  $("library-notice").textContent = "";
  $("library-more").hidden = true;
  if (!append && ["emoji", "sticker", "tapback"].includes(kind)) {
    const choices = emojiGroups.filter(
      ([icon, name]) => icon === term || name.includes(term.toLowerCase()),
    );
    if (kind === "tapback" && term.length <= 64 && (!graphemes || Array.from(graphemes.segment(term)).length === 1)
        && /[\p{Extended_Pictographic}\p{Regional_Indicator}\u20E3]/u.test(term)
        && !choices.some(([icon]) => icon === term)) {
      choices.unshift([term, term]);
    }
    for (const [icon, name] of choices) {
      const button = element("button", "emoji-tile", icon);
      button.setAttribute("aria-label", name);
      button.onclick = () => {
        if (kind === "tapback") {
          $("library-sheet").close();
          reactWith(icon);
        } else if (kind === "sticker") emojiSticker(icon, name);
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
    if (kind === "emoji" || kind === "tapback") return;
  }
  try {
    const online = kind === "gif" && onlineGifs;
    if (online && !term) {
      $("library-notice").textContent = "Search for an animated GIF.";
      return;
    }
    const query = new URLSearchParams({
      kind: kind === "shared" ? sharedKind : kind === "photos" ? "photo" : kind, q: term, offset: libraryPage,
    });
    if (kind === "shared") query.set("chat", active.id);
    const result = await request((online ? "api/gifs?" : "api/library?") + query);
    const rows = online ? result.rows : result;
    if (version !== libraryVersion || !$("library-sheet").open) return;
    libraryPage = online ? result.next : libraryPage + rows.length;
    $("library-more").hidden = online ? result.next == null : rows.length < 30;
    for (const file of rows) {
      if (sharedList) {
        const row = element("div", "shared-file");
        row.append(attachmentElement(file, {id:active.id}, "gallery"));
        if (file.time) row.append(element("small", "", dates.format(file.time)));
        grid.append(row);
        continue;
      }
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
          if (kind === "shared") {
            const image = await libraryImage(button);
            if (image && version === libraryVersion && $("library-sheet").open && active === chat)
              openMedia({file, image, url: image.src});
            return;
          }
          const res = await attachmentResponse(file, false, libraryController.signal);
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
          if (version === libraryVersion) $("library-notice").textContent = error.message;
        } finally {
          button.disabled = false;
        }
      };
      // Only fetch a thumbnail when its tile is near the scroll viewport.
      tileFiles.set(button, { file, version });
      const animated = /gif/i.test((file.mime || "") + file.name);
      if (!animated || !matchMedia("(prefers-reduced-motion: reduce)").matches) libraryObserver.observe(button);
    }
    if (!grid.childElementCount) {
      const type = kind === "shared" ? {photo:"photos",video:"videos",file:"files"}[sharedKind] : "images";
      $("library-notice").textContent = term ? "No matching "+type+"." : kind === "shared" ? "No shared "+type+" in this conversation yet." : "Your shared media will appear here.";
    }
  } catch (e) {
    if (version === libraryVersion) $("library-notice").textContent = e.message;
  }
}
const tileFiles = new WeakMap();
function libraryImage(button) {
  const item = tileFiles.get(button);
  if (item.image) return item.image;
  item.image = (async () => {
    const blob = await (await attachmentResponse(item.file, true, libraryController.signal)).blob();
    if (!button.isConnected || item.version !== libraryVersion || !$("library-sheet").open) return;
    const url = URL.createObjectURL(blob);
    libraryURLs.add(url);
    const img = new Image();
    img.alt = item.file.name || "Image attachment";
    img.src = url;
    try {
      await img.decode();
    } catch {
      libraryURLs.delete(url);
      URL.revokeObjectURL(url);
      throw Error("Image preview unavailable.");
    }
    if (!button.isConnected || item.version !== libraryVersion || !$("library-sheet").open) return;
    button.replaceChildren(img);
    return img;
  })().catch(error => { item.image = null; throw error; });
  return item.image;
}
const libraryObserver = new IntersectionObserver(
  (entries) => {
    for (const { target, isIntersecting } of entries) {
      if (target.isConnected && isIntersecting) pendingTiles.add(target);
      else pendingTiles.delete(target);
    }
    loadVisibleTiles();
  },
  { root: $("library-grid"), rootMargin: "40px" },
);
function loadVisibleTiles() {
  while (loadingTiles < 3 && pendingTiles.size) {
    const tile = pendingTiles.values().next().value;
    pendingTiles.delete(tile);
    libraryObserver.unobserve(tile);
    if (!tile.isConnected || tileFiles.get(tile)?.version !== libraryVersion) continue;
    loadingTiles++;
    libraryImage(tile).catch(() => {}).finally(() => {
      loadingTiles--;
      loadVisibleTiles();
    });
  }
}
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
  threadRoot,threadPart,threadVersion=0,threadTarget,
  threadChat,
  threadPages = 1, threadSnapshot = "";
function decorateMessage(row, li, bubble, openingUnread) {
  messageEffect(row, li, bubble, openingUnread);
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
  bubble.ondblclick = event => {
    if (event.target.closest("button, audio, video, a") || bubble.inert) return;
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
  const mine = row.reactions?.find(r => cleanHandles().includes(r.sender));
  const icons = new Set(["❤️", "👍", "👎", "😂", "‼️", "❓"]);
  if (mine?.icon) icons.add(mine.icon);
  $("tapbacks").replaceChildren(
    ...Array.from(icons, (icon) => {
      const on = mine?.icon === icon;
      const b = element("button", "", icon);
      b.setAttribute("aria-pressed", String(!!on));
      b.setAttribute("aria-label", (on ? "Remove " : "Add ") + icon);
      b.onclick = () => reactWith(icon);
      return b;
    }),
  );
  const moreEmoji = element("button", "more-emoji", "+");
  moreEmoji.setAttribute("aria-label", "Choose emoji Tapback");
  moreEmoji.onclick = () => openLibrary("tapback");
  $("tapbacks").append(moreEmoji);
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
  if (row.text && (!row.files?.length || row.runs?.some(run => run.text)) &&
      (effectFor(row.effect)?.name !== "Invisible Ink" || revealedInk.has(inkKey(row)))) {
    add("Copy", async () => {
      try {
        await navigator.clipboard.writeText(row.text);
        $("message-sheet").close();
      } catch {
        $("action-error").textContent = "Clipboard unavailable. Select the message text to copy it.";
      }
    });
  }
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
function reactWith(icon) {
  const on = actionRow.reactions?.some(r => cleanHandles().includes(r.sender) && r.icon === icon);
  submitAction({ action: "react", icon, enabled: !on });
}
async function submitAction(data) {
  if (actionPending || active !== actionChat) return;
  actionPending = true;
  const chat = actionChat;
  try {
    await request("api/action?" + new URLSearchParams({ chat: chat.id }), {
      method: "POST",
      body: JSON.stringify({ id: actionRow.id, part:actionRow.part, ...data }),
    });
    $("message-sheet").close();
    if (active === chat) await loadHistory();
  } catch (e) {
    $("action-error").textContent = e.message;
  } finally {
    actionPending = false;
  }
}
$("edit-save").onclick = () => {
  const text=$("edit-body").value;
  const spans=rebaseSpans(actionRow.text,text,spansForRuns(actionRow.runs || []));
  submitAction({ action:"edit",text,spans:spans.length?spans:undefined });
};
async function openThread(row) {
  threadRoot = row.parent || row.id;
  threadPart = row.parent
    ? row.replyPart == null
      ? undefined
      : Number(row.replyPart.split(":")[0])
    : row.part;
  threadVersion++;
  threadTarget = null;
  threadChat = active;
  threadPages = 1;
  threadSnapshot = "";
  $("thread-reply").disabled = true;
  $("thread-rows").replaceChildren();
  $("thread-error").hidden = $("thread-retry").hidden = true;
  $("thread-more").hidden = true;
  $("thread-sheet").showModal();
  await refreshReplies();
}
async function refreshReplies() {
  if (!$("thread-sheet").open) return;
  const root = threadRoot, chat = threadChat, version = ++threadVersion;
  const rows = [], button = $("thread-more"), pane = $("thread-rows");
  button.disabled = true;
  try {
    let hasMore = false;
    for (let page = 0; page < threadPages; page++) {
      const batch = await request("api/thread?" + new URLSearchParams({
        chat: chat.id, root, offset: page * pageSize,
        ...(threadPart != null && { part: threadPart }),
      }));
      if (version !== threadVersion || chat !== active || !$("thread-sheet").open) return;
      rows.push(...batch);
      hasMore = batch.length === pageSize;
      if (!hasMore) break;
    }
    button.hidden = !hasMore;
    $("thread-error").hidden = $("thread-retry").hidden = true;
    const snapshot = JSON.stringify(rows);
    if (snapshot === threadSnapshot) return;
    threadSnapshot = snapshot;
    const follow = !pane.childElementCount || pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 16;
    const position = pane.scrollTop, fragment = document.createDocumentFragment();
    const focused = document.activeElement;
    const focusedRow = focused?.closest("#thread-rows li");
    const focusIndex = focusedRow ? [...focusedRow.querySelectorAll("button,video,audio")].indexOf(focused) : -1;
    threadTarget = null;
    for (const message of rows) {
      for (const row of expandParts(message)) {
        if (row.id === root && threadPart != null && row.part != null && row.part !== threadPart) continue;
        const li = element("li", row.mine ? "mine" : ""),
          bubble = element("div", "bubble");
        renderBody(bubble, row, true);
        li.dataset.messageId = row.id;
        if (row.part != null) li.dataset.part = row.part;
        const line = element("div", "bubble-line");
        line.append(bubble);
        li.append(element("small", "", row.mine ? "You" : clean(row.display_sender || row.sender)), line);
        messageEffect(row, li, bubble, false, $("thread-sheet"));
        fragment.append(li);
        threadTarget ??= row;
      }
    }
    $("thread-reply").disabled = !threadTarget;
    if (!rows.length) fragment.append(element("li", "empty", "Original message unavailable."));
    pane.replaceChildren(fragment);
    releaseMedia(true);
    if (focusIndex >= 0) {
      const restored = [...pane.children].find(li => li.dataset.messageId === focusedRow.dataset.messageId && li.dataset.part === focusedRow.dataset.part);
      restored?.querySelectorAll("button,video,audio")[focusIndex]?.focus({preventScroll:true});
    }
    pane.scrollTop = follow ? pane.scrollHeight : position;
  } catch (e) {
    if (version === threadVersion && $("thread-sheet").open) {
      $("thread-error").textContent = e.message;
      $("thread-error").hidden = $("thread-retry").hidden = false;
    }
  } finally {
    if (version === threadVersion) button.disabled = false;
  }
}
$("thread-retry").onclick = refreshReplies;
$("thread-more").onclick = () => {
  threadPages++;
  refreshReplies();
};
$("thread-sheet").onclose = () => {
  if ($("thread-sheet").open) return;
  threadVersion++;
  threadTarget = null;
  threadSnapshot = "";
  $("thread-rows").replaceChildren();
  releaseMedia(true);
};
$("thread-reply").onclick = () => {
  if (!active || !threadTarget) return;
  replyTargets.set(active.id, threadTarget);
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
  draftFormats.clear();threadTarget=null;threadVersion++;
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

let archiveVersion = 0, archiveTimer, archiveOffset = 0;
const archiveSheet = $("unmatched-sheet");
const archiveDate = new Intl.DateTimeFormat(undefined, {dateStyle:"medium",timeStyle:"short"});
$("unmatched-open").onclick = () => {
  archiveSheet.showModal();
  loadUnmatched(0);
};
$("unmatched-search").oninput = () => {
  clearTimeout(archiveTimer);
  archiveVersion++;
  archiveTimer = setTimeout(() => loadUnmatched(0), 200);
};
$("unmatched-newer").onclick = () => loadUnmatched(Math.max(0,archiveOffset-pageSize));
$("unmatched-older").onclick = () => loadUnmatched(archiveOffset+pageSize);
archiveSheet.onclose = () => {
  clearTimeout(archiveTimer);
  archiveVersion++;
  $("unmatched-search").value = "";
  $("unmatched-rows").replaceChildren();
  releaseMedia(true);
};
async function loadUnmatched(offset) {
  const version = ++archiveVersion, pane = $("unmatched-rows");
  const q = $("unmatched-search").value.trim();
  $("unmatched-status").textContent = "Loading…";
  try {
    const rows = await request("api/unmatched?" + new URLSearchParams({q,offset}));
    if (version !== archiveVersion || !archiveSheet.open) return;
    archiveOffset = offset;
    const list = document.createDocumentFragment();
    for (const row of rows) {
      const item = element("li","archive-entry");
      const header = element("header");
      header.append(element("strong","",row.mine ? "You" : clean(row.sender) || "Unknown sender"),
        element("time","",archiveDate.format(row.time)));
      item.append(header);
      const showContent = () => {
        if (row.text || !row.files.length) item.append(element("p","",row.text || "Message event"));
        for (const file of row.files) item.append(attachmentElement(file,row,"archive"));
      };
      if (effectFor(row.effect)?.name === "Invisible Ink") {
        const reveal = element("button","link","Reveal invisible ink");
        reveal.onclick = () => { reveal.remove(); showContent(); };
        item.append(reveal);
      } else showContent();
      list.append(item);
    }
    pane.replaceChildren(list);
    releaseMedia(true);
    pane.scrollTop = 0;
    $("unmatched-newer").hidden = !offset;
    $("unmatched-older").hidden = rows.length < pageSize;
    $("unmatched-status").textContent = rows.length ? "" : "No matching messages.";
  } catch (error) {
    if (archiveSheet.open && version === archiveVersion) $("unmatched-status").textContent = error.message;
  }
}
