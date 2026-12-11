"use strict";
const effects = [
  ["Slam", "impact"],
  ["Loud", "loud"],
  ["Gentle", "gentle"],
  ["Invisible Ink", "invisibleink"],
  ["Echo", "CKEchoEffect"],
  ["Spotlight", "CKSpotlightEffect"],
  ["Balloons", "CKHappyBirthdayEffect"],
  ["Confetti", "CKConfettiEffect"],
  ["Love", "CKHeartEffect"],
  ["Lasers", "CKLasersEffect"],
  ["Fireworks", "CKFireworksEffect"],
  ["Shooting Star", "CKShootingStarEffect"],
  ["Celebration", "CKSparklesEffect"],
].map(([name, code], i) => ({
  name,
  id: (i < 4 ? "com.apple.MobileSMS.expressivesend." : "com.apple.messages.effect.") + code,
  screen: i >= 4,
}));
const draftEffects = new Map(),
  playedEffects = new Set(),
  revealedInk = new Set();
let selectedEffect,
  previewChat,
  cancelEffect = () => {};
function effectFor(id) {
  return effects.find((e) => e.id === id);
}
const phraseEffects = new Map([
  ["congratulations", "Confetti"], ["congrats", "Confetti"],
  ["happy birthday", "Balloons"], ["happy new year", "Fireworks"],
  ["happy chinese new year", "Celebration"], ["happy lunar new year", "Celebration"],
  ["pew pew", "Lasers"],
]);
function composeEffect(chat, text) {
  if (draftEffects.has(chat)) return effectFor(draftEffects.get(chat));
  const phrase = text.trim().toLowerCase().replace(/!+$/, "").trimEnd();
  const name = phraseEffects.get(phrase);
  return name && effects.find(effect => effect.name === name);
}
function stopEffects() {
  cancelEffect();
  cancelEffect = () => {};
}
function showDraftEffect() {
  const effect = composeEffect(active?.id, drafts.get(active?.id) || "");
  $("chosen-effect").hidden = !effect;
  $("change-effect").textContent = effect?.name || "";
}
function openEffects() {
  if (!active) return;
  previewChat = active.id;captureTextSelection();
  selectedEffect = composeEffect(active.id, $("draft").value) || effects[0];
  $("effect-sample").textContent = $("draft").value.trim() || "iMessage";
  $("effect-send").hidden = !$("draft").value.trim();
  $("effect-picker").showModal();
  chooseEffect(selectedEffect);
}
function chooseEffect(effect) {
  textMode=false;$("text-tab").setAttribute("aria-pressed","false");$("effect-none").textContent="No effect";
  selectedEffect = effect;
  $("effect-sample").textContent=$("draft").value.trim() || "iMessage";

  $("screen-tab").setAttribute("aria-pressed", String(effect.screen));
  $("bubble-tab").setAttribute("aria-pressed", String(!effect.screen));
  $("effect-options").replaceChildren(
    ...effects
      .filter((e) => e.screen === effect.screen)
      .map((e) => {
        const button = element("button", "effect-option", e.name);
        button.setAttribute("aria-pressed", String(e === effect));
        button.onclick = () => chooseEffect(e);
        return button;
      }),
  );
  animateEffect(effect, $("effect-sample"), $("effect-stage"));
}
$("screen-tab").onclick = () => chooseEffect(effects.find((e) => e.screen));
$("bubble-tab").onclick = () => chooseEffect(effects[0]);
function applyEffect(send) {
  if (active?.id !== previewChat) return;
  if (textMode) commitTextSelection();
  else draftEffects.set(previewChat, selectedEffect.id);
  showDraftEffect();
  $("effect-picker").close();
  $("draft").focus();
  if (send) $("composer").requestSubmit();
}
$("effect-apply").onclick = () => applyEffect(false);
$("effect-send").onclick = () => applyEffect(true);
$("effect-none").onclick = () => {
  if(textMode){if(active?.id===previewChat)saveDraftFormat(previewChat,replaceStyles(draftFormats.get(previewChat)||[],selectionStart,selectionEnd,[]));}
  else draftEffects.set(previewChat, "");
  showDraftEffect();
  $("effect-picker").close();
};
$("effect-picker").addEventListener("close", stopEffects);
$("change-effect").onclick = openEffects;
$("remove-effect").onclick = () => {
  draftEffects.set(active?.id, "");
  showDraftEffect();
  $("draft").focus();
};

function animateEffect(effect, bubble, stage) {
  stopEffects();
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  if (!effect.screen) {
    const frames = {
      Slam: [
        { transform: "translateY(-55px) scale(1.28)", opacity: 0.3 },
        { transform: "scale(1.13,.83)", offset: 0.45 },
        { transform: "scale(.96,1.06)", offset: 0.63 },
        { transform: "none" },
      ],
      Loud: [
        { transform: "scale(.9)" },
        { transform: "scale(1.48)", offset: 0.28 },
        { transform: "scale(1.23) rotate(2deg)", offset: 0.43 },
        { transform: "scale(1.3) rotate(-2deg)", offset: 0.55 },
        { transform: "none" },
      ],
      Gentle: [
        { transform: "scale(.35)", opacity: 0.2 },
        { transform: "scale(.55)", opacity: 0.55, offset: 0.64 },
        { transform: "none", opacity: 1 },
      ],
      "Invisible Ink": [
        { filter: "blur(7px)", opacity: 0.3 },
        { filter: "blur(4px)", offset: 0.6 },
        { filter: "none", opacity: 1 },
      ],
    };
    const animation = bubble.animate(frames[effect.name], {
      duration: effect.name === "Gentle" ? 1700 : 1050,
      easing: "ease-out",
    });
    cancelEffect = () => animation.cancel();
    return;
  }
  const canvas = document.createElement("canvas");
  canvas.className = "screen-effect";
  canvas.setAttribute("aria-hidden", "true");
  stage.append(canvas);
  const ctx = canvas.getContext("2d"),
    w = canvas.clientWidth,
    h = canvas.clientHeight;
  if (!w || !h || !ctx) {
    canvas.remove();
    return;
  }
  const scale = Math.min(2, window.devicePixelRatio || 1);
  canvas.width = w * scale;
  canvas.height = h * scale;
  ctx.scale(scale, scale);
  const bounds = canvas.getBoundingClientRect(), message = bubble.getBoundingClientRect();
  const originX = Math.max(0, Math.min(w, message.left + message.width / 2 - bounds.left));
  const originY = Math.max(0, Math.min(h, message.top + message.height / 2 - bounds.top));
  const bubbleStyle = getComputedStyle(bubble);
  const colors = ["#ff526e", "#728bff", "#ffc754", "#42cbb1", "#e979e8", "#32a8ff"];
  const particles = Array.from({ length: effect.name === "Echo" ? 22 : 92 }, (_, i) => ({
    x: Math.random(),
    y: Math.random(),
    angle: Math.random() * Math.PI * 2,
    speed: 0.4 + Math.random() * 0.6,
    color: colors[i % colors.length],
    r: 3 + Math.random() * 4,
  }));
  const start = performance.now(),
    duration = 2450;
  let frame;
  const stop = () => {
    cancelAnimationFrame(frame);
    canvas.remove();
  };
  cancelEffect = stop;
  const text = bubble.textContent.trim().slice(0, 28) || "iMessage";
  function draw(now) {
    const t = (now - start) / duration;
    if (t >= 1 || !canvas.isConnected) {
      stop();
      return;
    }
    ctx.clearRect(0, 0, w, h);
    ctx.globalAlpha = Math.min(1, t * 10, (1 - t) * 5);
    if (effect.name === "Spotlight") {
      const focus = Math.min(t * 3.5, 1);
      const gx = originX + (1 - focus) * (w / 2 - originX);
      const gy = originY * focus;
      const radius = Math.max(48, Math.min(w * .65, message.width * .78));
      const gradient = ctx.createRadialGradient(gx, gy, 0, gx, gy, radius * 1.6);
      gradient.addColorStop(0, "#fff2c800");
      gradient.addColorStop(.46, "#fffac609");
      gradient.addColorStop(.8, "#181b2899");
      gradient.addColorStop(1, "#10131deb");
      ctx.fillStyle = gradient;
      ctx.fillRect(0, 0, w, h);
    } else if (effect.name === "Love") {
      const size = Math.min(w * .37, h * .29) * Math.min(1, t * 4);
      const rise = Math.max(0, (t - .25) / .75);
      ctx.save();
      ctx.translate(originX + (w / 2 - originX) * rise, originY - rise * (originY + size));
      ctx.scale(size, size);
      const shine = ctx.createRadialGradient(-.23, -.23, .02, 0, .1, .8);
      shine.addColorStop(0, "#ffb2c2");
      shine.addColorStop(.36, "#ff5079");
      shine.addColorStop(1, "#ba1648");
      ctx.fillStyle = shine;
      ctx.beginPath();
      ctx.moveTo(0, .55);
      ctx.bezierCurveTo(-.95, -.02, -.52, -.77, 0, -.36);
      ctx.bezierCurveTo(.52, -.77, .95, -.02, 0, .55);
      ctx.fill();
      ctx.restore();
    } else if (effect.name === "Shooting Star") {
      const x = w * (1.2 - 1.5 * t),
        y = h * (0.05 + 0.73 * t);
      const g = ctx.createLinearGradient(x, y, x + w * 0.36, y - h * 0.21);
      g.addColorStop(0, "#ffe49a");
      g.addColorStop(1, "#ffcf6a00");
      ctx.beginPath();
      ctx.moveTo(x + w * 0.36, y - h * 0.21);
      ctx.lineTo(x, y - 4);
      ctx.lineTo(x + 4, y + 5);
      ctx.fillStyle = g;
      ctx.fill();
      ctx.fillStyle = "#ffc751";
      ctx.font = "32px system-ui";
      ctx.fillText("✦", x - 10, y + 8);
    } else {
      if (effect.name === "Lasers" || effect.name === "Fireworks") {
        ctx.fillStyle = "#080b20d9";
        ctx.fillRect(0, 0, w, h);
      }
      particles.forEach((p, i) => {
        ctx.save();
        ctx.fillStyle = ctx.strokeStyle = p.color;
        if (effect.name === "Confetti") {
          ctx.translate(
            p.x * w + 20 * Math.sin(t * 8 + p.angle),
            (((p.y + t * p.speed * 1.7) % 1.5) - 0.24) * h,
          );
          ctx.rotate(p.angle + t * 9);
          ctx.fillRect(0, 0, p.r * 1.5, 3);
        } else if (effect.name === "Balloons") {
          if (i < 24) {
            const x = p.x * w + 16 * Math.sin(t * 4 + p.angle),
              y = h * (1.4 + p.y * 0.8 - t * (1.2 + p.speed));
            const radius = p.r * 3;
            const gloss = ctx.createRadialGradient(x-radius*.36, y-radius*.48, 0, x, y, radius*1.3);
            gloss.addColorStop(0, "#fff"); gloss.addColorStop(.3, p.color); gloss.addColorStop(1, p.color+"c5");
            ctx.fillStyle = gloss;
            ctx.beginPath();
            ctx.ellipse(x, y, radius, radius*1.25, 0, 0, 2 * Math.PI);
            ctx.fill();
            ctx.strokeStyle = "#9998";
            ctx.beginPath();
            ctx.moveTo(x, y + radius*1.25);
            ctx.quadraticCurveTo(x + 9, y + radius*1.7, x, y + radius*2.5);
            ctx.stroke();
          }
        } else if (effect.name === "Echo") {
          const progress = Math.max(0, t - p.y * 0.35);
          const x = originX + Math.cos(p.angle) * w * progress * p.speed,
            y = originY + Math.sin(p.angle) * h * progress;
          ctx.font = "13px system-ui";
          const width = Math.min(w * 0.44, ctx.measureText(text).width + 20);
          ctx.globalAlpha *= 0.65 * p.speed;
          ctx.fillStyle = bubbleStyle.backgroundColor;
          ctx.beginPath();
          ctx.roundRect(x - width / 2, y, width, 23, 11);
          ctx.fill();
          ctx.fillStyle = bubbleStyle.color;
          ctx.textAlign = "center";
          ctx.fillText(text, x, y + 16, width - 12);
        } else if (effect.name === "Lasers") {
          if (i < 10) {
            ctx.lineWidth = 2;
            ctx.shadowBlur = 9;
            ctx.shadowColor = p.color;
            ctx.beginPath();
            ctx.moveTo(originX, originY);
            ctx.lineTo(originX + Math.cos(p.angle + t * 4) * (w+h), originY + Math.sin(p.angle + t * 4) * (w+h));
            ctx.stroke();
          }
        } else {
          const burst = Math.floor(i / 23),
            clock = (t * 1.5 + burst * 0.23) % 1;
          const x = w * (0.15 + burst * 0.23) + Math.cos(p.angle) * clock * Math.min(w, h) * 0.33 * p.speed;
          const y =
            h * (0.28 + (burst % 2) * 0.18) +
            Math.sin(p.angle) * clock * Math.min(w, h) * 0.33 * p.speed +
            clock * clock * 35;
          ctx.globalAlpha *= 1 - clock;
          if (effect.name === "Celebration") {
            ctx.fillStyle = "#ffcf64";
            ctx.font = p.r * 2.3 + "px system-ui";
            ctx.fillText("✦", x, y);
          } else {
            ctx.beginPath();
            ctx.arc(x, y, 2, 0, 2 * Math.PI);
            ctx.fill();
          }
        }
        ctx.restore();
      });
    }
    frame = requestAnimationFrame(draw);
  }
  frame = requestAnimationFrame(draw);
}

function inkKey(row){return JSON.stringify([row.id,row.part ?? 0]);}
function messageEffect(row, li, bubble, openingUnread, stage = $("thread")) {
  const messageEffect = effectFor(row.effect);
  const effect = !row.index || messageEffect?.name === "Invisible Ink" ? messageEffect : null;
  const hasWordEffect = !!bubble.querySelector(".word-effect");
  if (row.withdrawn || (!effect && !hasWordEffect)) return;
  const replay = element(
    "button",
    "message-link",
    effect?.name === "Invisible Ink" ? "Reveal invisible ink" : "Replay " + (effect?.name || "text effect"),
  );
  function play() {
    if (effect?.name === "Invisible Ink") {
      revealedInk.add(inkKey(row));
      bubble.removeAttribute("aria-hidden");
      bubble.inert = false;
      bubble.classList.remove("ink-covered");
      replay.textContent = "Replay invisible ink";
    }
    if (hasWordEffect) {
      bubble.classList.remove("word-effects-idle");
      for (const animation of bubble.getAnimations({subtree: true})) {
        if (animation.animationName?.startsWith("word-")) {
          animation.currentTime = 0;
          animation.play();
        }
      }
    }
    if (effect) animateEffect(effect, bubble, stage);
  }
  const visibleStage = stage === $("thread-sheet") || !document.querySelector("dialog[open]");
  const recent = visibleStage && (openingUnread || Math.abs(Date.now() - row.time) < 20000) && !document.hidden;
  if (hasWordEffect) {
    const key = "text:" + inkKey(row);
    bubble.classList.toggle("word-effects-idle", !recent || playedEffects.has(key));
    playedEffects.add(key);
  }
  if (effect?.name === "Invisible Ink") {
    if (!revealedInk.has(inkKey(row))) {
      bubble.classList.add("ink-covered");
      bubble.inert = true;
      bubble.setAttribute("aria-hidden", "true");
      const cover = element("button", "ink-cover");
      cover.setAttribute("aria-label", "Reveal message");
      cover.onclick = () => {
        cover.remove();
        play();
      };
      li.querySelector(".bubble-line").append(cover);
    } else replay.textContent = "Replay invisible ink";
  } else if (effect && !playedEffects.has(row.id) && recent) {
    requestAnimationFrame(() => {
      if (li.isConnected && !document.hidden && !playedEffects.has(row.id)) {
        playedEffects.add(row.id);
        play();
      }
    });
  }
  replay.onclick = () => {
    li.querySelector(".ink-cover")?.remove();
    play();
  };
  li.append(replay);
}

// Holding Send opens the native-style effect picker; releasing must not send.
let sendHold,
  heldSend = false;
const sendButton = $("send");
sendButton.addEventListener("pointerdown", (e) => {
  if (e.button !== 0 || sendButton.disabled) return;
  heldSend = false;
  sendHold = setTimeout(() => {
    heldSend = true;
    openEffects();
  }, 480);
});
for (const event of ["pointerup", "pointercancel", "pointerleave"])
  sendButton.addEventListener(event, () => clearTimeout(sendHold));
sendButton.addEventListener("contextmenu", (e) => {
  e.preventDefault();
  clearTimeout(sendHold);
  heldSend = true;
  if (!$("effect-picker").open) openEffects();
});
sendButton.addEventListener("click", (e) => {
  if (heldSend) {
    e.preventDefault();
    heldSend = false;
  }
});

const draftFormats = new Map();
const characterFlags = ["bold", "italic", "underline", "strikethrough"];
const characterEffects = ["big", "small", "shake", "nod", "explode", "ripple", "bloom", "jitter"];
let selectionStart = 0,
  selectionEnd = 0,
  selectedStyles = [],
  textMode = false;

const graphemes = typeof Intl.Segmenter === "function" ? new Intl.Segmenter() : null;
function appendStyledText(node, text, styles = []) {
  if (!text) return;
  const names = styles.filter((s) => characterEffects.includes(s) || characterFlags.includes(s));
  if (!names.length) {
    node.append(text);
    return;
  }
  const effect = names.find((s) => characterEffects.includes(s));
  const classes = names.map((s) => "text-" + s).join(" ");
  if (!effect) {
    node.append(element("span", classes, text));
    return;
  }
  const separateLetters = graphemes && ["ripple", "jitter", "explode", "bloom"].includes(effect);
  for (const chunk of text.split(/(\s+)/u)) {
    if (!chunk || !chunk.trim()) {
      node.append(chunk);
      continue;
    }
    const word = element("span", "word-effect " + classes, chunk);
    if (separateLetters && chunk.length > 1) {
      const clusters = Array.from(graphemes.segment(chunk), (g) => g.segment);
      if (clusters.length > 1) {
        word.classList.add("letter-effect");
        word.replaceChildren(...clusters.map((g) => element("span", "effect-letter", g)));
      }
    }
    node.append(word);
  }
}
function spansForRuns(runs) {
  let offset = 0;
  const spans = [];
  for (const run of runs) {
    const start = offset;
    offset += run.text?.length || 0;
    if (run.styles?.length && start !== offset) spans.push({ start, end: offset, styles: run.styles });
  }
  return spans;
}
function replaceStyles(spans, start, end, styles) {
  const result = [];
  for (const span of spans) {
    if (span.end <= start || span.start >= end) {
      result.push(span);
      continue;
    }
    if (span.start < start) result.push({ ...span, end: start });
    if (span.end > end) result.push({ ...span, start: end });
  }
  if (styles.length && end > start) result.push({ start, end, styles: [...styles] });
  result.sort((a, b) => a.start - b.start);
  const merged = [];
  for (const span of result) {
    const last = merged.at(-1);
    if (last?.end === span.start && last.styles.join() === span.styles.join()) last.end = span.end;
    else merged.push({ ...span });
  }
  return merged;
}
function rebaseSpans(before, after, spans) {
  if (!spans.length || before === after) return spans;
  // Browser selections and Apple's attributed ranges both use UTF-16 offsets.
  // Compare code points so equal surrogate halves never split an emoji.
  let start = 0,
    oldEnd = before.length,
    newEnd = after.length;
  while (start < oldEnd && start < newEnd && before.codePointAt(start) === after.codePointAt(start))
    start += before.codePointAt(start) > 0xffff ? 2 : 1;
  function previous(text, end) {
    const n = text.charCodeAt(end - 1);
    return n >= 0xdc00 &&
      n <= 0xdfff &&
      end - 2 >= start &&
      text.charCodeAt(end - 2) >= 0xd800 &&
      text.charCodeAt(end - 2) <= 0xdbff
      ? end - 2
      : end - 1;
  }
  while (oldEnd > start && newEnd > start) {
    const a = previous(before, oldEnd),
      b = previous(after, newEnd);
    if (before.slice(a, oldEnd) !== after.slice(b, newEnd)) break;
    oldEnd = a;
    newEnd = b;
  }
  const delta = newEnd - oldEnd,
    rebased = [];
  for (const span of spans) {
    if (span.end <= start) rebased.push(span);
    else if (span.start >= oldEnd)
      rebased.push({ ...span, start: span.start + delta, end: span.end + delta });
    else {
      const begin = span.start < start ? span.start : span.start === start ? start : newEnd;
      const end = span.end >= oldEnd ? span.end + delta : start;
      if (end > begin) rebased.push({ ...span, start: begin, end });
    }
  }
  return rebased;
}
function saveDraftFormat(chat, spans) {
  if (spans.length) draftFormats.set(chat, spans);
  else draftFormats.delete(chat);
  if (chat === active?.id) showDraftFormatting();
}
function showDraftFormatting() {
  const spans = draftFormats.get(active?.id) || [],
    preview = $("format-preview"),
    text = $("draft").value;
  preview.replaceChildren();
  $("format-bar").hidden = !spans.length;
  let offset = 0;
  for (const range of spans) {
    preview.append(text.slice(offset, range.start));
    appendStyledText(preview, text.slice(range.start, range.end), range.styles);
    offset = range.end;
  }
  if (spans.length) preview.append(text.slice(offset));
}
function updateDraftFormat() {
  const spans = draftFormats.get(active.id);
  if (spans) saveDraftFormat(active.id, rebaseSpans(drafts.get(active.id) || "", $("draft").value, spans));
}
function captureTextSelection() {
  const draft = $("draft"),
    hasSelection = draft.selectionEnd > draft.selectionStart;
  selectionStart = hasSelection ? draft.selectionStart : 0;
  selectionEnd = hasSelection ? draft.selectionEnd : draft.value.length;
  const span = draftFormats.get(active.id)?.find((s) => s.start <= selectionStart && s.end >= selectionEnd);
  selectedStyles = span ? [...span.styles] : [];
  $("text-tab").disabled = !draft.value.length;
}
function selectTextStyle(style) {
  if (characterFlags.includes(style)) {
    const next = new Set(selectedStyles.filter((s) => characterFlags.includes(s)));
    if (next.has(style)) next.delete(style);
    else next.add(style);
    selectedStyles = characterFlags.filter((s) => next.has(s));
  } else selectedStyles = selectedStyles.includes(style) ? [] : [style];
  showTextOptions();
}
function showTextOptions() {
  textMode = true;
  stopEffects();
  for (const name of ["text", "bubble", "screen"])
    $(name + "-tab").setAttribute("aria-pressed", String(name === "text"));
  $("effect-none").textContent = "Clear formatting";
  const sample = $("effect-sample");
  sample.replaceChildren();
  appendStyledText(sample, $("draft").value.slice(selectionStart, selectionEnd), selectedStyles);
  const options = $("effect-options");
  options.replaceChildren(
    ...[...characterFlags, ...characterEffects].map((style) => {
      const name = style === "strikethrough" ? "Strikethrough" : style[0].toUpperCase() + style.slice(1);
      const button = element(
        "button",
        "effect-option" + (characterFlags.includes(style) ? " text-" + style : ""),
        name,
      );
      button.setAttribute("aria-pressed", String(selectedStyles.includes(style)));
      button.onclick = () => selectTextStyle(style);
      return button;
    }),
  );
}
function commitTextSelection() {
  const spans = replaceStyles(
    draftFormats.get(previewChat) || [],
    selectionStart,
    selectionEnd,
    selectedStyles,
  );
  saveDraftFormat(previewChat, spans);
}
$("text-tab").onclick = showTextOptions;
$("format-preview").onclick = () => {
  openEffects();
  showTextOptions();
};
$("format-clear").onclick = () => {
  saveDraftFormat(active.id, []);
  $("draft").focus();
};
