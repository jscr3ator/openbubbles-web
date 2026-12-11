"use strict";

// Keep the current page's image elements alive when new messages arrive.
const mediaItems = new Map();
const pendingPreviews = new Set();
let activePreviews = 0, viewerItem;
const mediaObserver = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    const item = mediaItems.get(target.dataset.mediaKey);
    if (!item || item.image || item.controller || item.failed) continue;
    if (isIntersecting) pendingPreviews.add(item);
    else pendingPreviews.delete(item);
  }
  drainPreviews();
}, {rootMargin:"180px"});

function drainPreviews() {
  while (activePreviews < 3 && pendingPreviews.size) {
    const item = pendingPreviews.values().next().value;
    pendingPreviews.delete(item);
    if (!item.button.isConnected) continue;
    activePreviews++;
    loadPreview(item).finally(() => { activePreviews--; drainPreviews(); });
  }
}

async function attachmentResponse(file, preview, signal) {
  const current = session;
  const query = new URLSearchParams({id:file.record});
  if (preview) query.set("preview", "1");
  const endpoint=file.record.startsWith("commons:")?"api/gif?":"api/attachment?";
  const response = await fetch(endpoint + query, {
    headers:apiHeaders, redirect:"error", cache:"no-store", signal
  });
  if (session !== current) throw new Error("Session closed.");
  if (!response.ok) {
    const problem = await response.json().catch(() => null);
    throw new Error(problem?.error || "Attachment unavailable.");
  }
  return response;
}

async function downloadOriginal(file) {
  const current = session;
  try {
    const blob = await (await attachmentResponse(file, false)).blob();
    if (session !== current) return;
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = file.name || "Attachment";
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  } catch (error) {
    if (current === session) status(error.message);
  }
}

async function loadPreview(item) {
  const {button, file} = item;
  const controller = new AbortController();
  item.controller = controller;
  try {
    const response = await attachmentResponse(file, true, controller.signal);
    if (!/^image\/(jpeg|png|gif|webp|avif)$/.test(response.headers.get("Content-Type")?.split(";")[0])) {
      throw new Error("Image preview unavailable.");
    }
    const blob = await response.blob();
    if (controller.signal.aborted) return;
    const img = new Image();
    img.alt = file.name || "Image attachment";
    img.decoding = "async";
    item.url = URL.createObjectURL(blob);
    img.src = item.url;
    await img.decode();
    if (controller.signal.aborted) return;
    // Give the bubble a definite width before it measures its contents.
    img.style.setProperty("--photo-width", Math.min(img.naturalWidth, 310 * img.naturalWidth / img.naturalHeight) + "px");
    const pane = button.closest("#thread-rows") || $("history");
    const atBottom = pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 40;
    item.image = img;
    button.replaceChildren(img);
    button.className = "media-preview ready";
    button.setAttribute("aria-label", "Open " + img.alt);
    button.onclick = () => openMedia(item);
    if (atBottom) pane.scrollTop = pane.scrollHeight;
    mediaObserver.unobserve(button);
  } catch {
    if (controller.signal.aborted) return;
    if (item.url) URL.revokeObjectURL(item.url);
    item.url = null;
    item.failed = true;
    mediaObserver.unobserve(button);
    button.className = "file-link";
    button.textContent = file.name || "Download attachment";
    button.setAttribute("aria-label", "Download " + button.textContent);
    button.onclick = () => downloadOriginal(file);
  } finally {
    item.controller = null;
  }
}

function isPhoto(file) {
  return /^image\/(gif|jpeg|png|webp|avif|heic|heif)(?:$|;)/i.test(file.mime || "") ||
    /\.(?:gif|jpe?g|png|webp|avif|hei[cf])$/i.test(file.name || "");
}

function attachmentElement(file, row, scope) {
  const key = JSON.stringify([scope, row.id, row.part, file.record]);
  let item = mediaItems.get(key);
  if (item) return item.button;
  const title = file.name || "Attachment";
  const button = element("button", "file-link", title);
  button.type = "button";
  button.dataset.record = file.record;
  button.dataset.mediaKey = key;
  button.onclick = () => downloadOriginal(file);
  item = {button, file};
  mediaItems.set(key, item);
  const video=/^video\//i.test(file.mime || "") || (!/^audio\//i.test(file.mime || "") && /\.(mov|m4v|mp4|webm)$/i.test(title));
  const sound=file.kind==="voice" || /^audio\//i.test(file.mime || "") || /\.(m4a|mp3|ogg|wav|caf)$/i.test(title);
  if(video || sound) {
    const wrap=element("div","playable"), play=element("button","file-link",video?"Play video":"Play audio");
    wrap.append(play,button);item.button=wrap;
    play.onclick=async()=>{
      play.disabled=true;const current=session,controller=new AbortController();item.controller=controller;
      try{
        const needsAudioPreview=/\.caf$/i.test(title);
        const response=needsAudioPreview ? await fetch("api/attachment?"+new URLSearchParams({id:file.record,audio:"1"}),{signal:controller.signal,headers:apiHeaders,cache:"no-store",redirect:"error"}) : await attachmentResponse(file,false,controller.signal);
        if(!response.ok)throw Error("Playback unavailable. Download the original file.");
        const blob=await response.blob();
        if(controller.signal.aborted||session!==current)return;
        const player=document.createElement(video?"video":"audio");player.controls=true;player.playsInline=true;player.style.maxWidth="100%";
        const ext = title.toLowerCase().split(".").pop();
        const fallback = {mov:"video/quicktime",webm:"video/webm",mp3:"audio/mpeg",wav:"audio/wav",ogg:"audio/ogg"};
        item.url=URL.createObjectURL(blob.slice(0,blob.size,needsAudioPreview?"audio/mp4":file.mime || fallback[ext] || (video?"video/mp4":"audio/mp4")));
        player.onerror = () => {
          const note = element("small", "", "Playback unavailable. Download the original file.");
          note.setAttribute("role","status");
          wrap.replaceChildren(note,button);
        };
        player.src=item.url;wrap.replaceChildren(player,button);
        player.play().catch(()=>{});
      }catch(e){if(!controller.signal.aborted)status(e.message);}finally{play.disabled=false;item.controller=null;}
    };
    return wrap;
  }
  if (isPhoto(file)) {
    const manual = file.bytes > 50 * 1024 * 1024 ||
      (matchMedia("(prefers-reduced-motion: reduce)").matches && /gif/i.test((file.mime || "") + title));
    button.className = "media-preview";
    button.textContent = manual ? "View " + title : "Loading image…";
    button.onclick = () => {
      if (!item.controller && !item.image) { pendingPreviews.add(item); drainPreviews(); }
    };
    if (!manual) mediaObserver.observe(button);
  }
  return button;
}

function openMedia(item) {
  viewerItem = item;
  const viewer = $("media-viewer");
  $("media-large").src = item.url;
  $("media-large").alt = item.image.alt;
  $("media-title").textContent = item.image.alt;
  viewer.showModal();
}

function releaseMedia(detachedOnly = false) {
  for (const [key, item] of mediaItems) {
    if (detachedOnly && item.button.isConnected) continue;
    if (item === viewerItem) $("media-viewer").close();
    mediaObserver.unobserve(item.button);
    pendingPreviews.delete(item);
    item.controller?.abort();
    if (item.url) URL.revokeObjectURL(item.url);
    mediaItems.delete(key);
  }
}
$("media-download").onclick = () => { if (viewerItem) downloadOriginal(viewerItem.file); };
$("media-viewer").addEventListener("close", () => {
  if ($("media-viewer").open) return;
  viewerItem = null;
  $("media-large").removeAttribute("src");
  $("media-large").alt = $("media-title").textContent = "";
});
