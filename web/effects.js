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
function stopEffects() {
  cancelEffect();
  cancelEffect = () => {};
}
function showDraftEffect() {
  const effect = effectFor(draftEffects.get(active?.id));
  $("chosen-effect").hidden = !effect;
  $("change-effect").textContent = effect?.name || "";
}
function openEffects() {
  if (!active) return;
  previewChat = active.id;
  selectedEffect = effectFor(draftEffects.get(active.id)) || effects[0];
  $("effect-sample").textContent = $("draft").value.trim() || "iMessage";
  $("effect-picker").showModal();
  chooseEffect(selectedEffect);
}
function chooseEffect(effect) {
  selectedEffect = effect;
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
$("effect-apply").onclick = () => {
  if (active?.id === previewChat) draftEffects.set(active.id, selectedEffect.id);
  showDraftEffect();
  $("effect-picker").close();
  $("draft").focus();
};
$("effect-none").onclick = () => {
  draftEffects.delete(previewChat);
  showDraftEffect();
  $("effect-picker").close();
};
$("effect-picker").addEventListener("close", stopEffects);
$("change-effect").onclick = openEffects;
$("remove-effect").onclick = () => {
  draftEffects.delete(active?.id);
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
      const gx = w * (0.35 + 0.25 * Math.sin(t * Math.PI)),
        gy = h * 0.52;
      const gradient = ctx.createRadialGradient(gx, gy, 0, gx, gy, Math.max(w, h) * 0.57);
      gradient.addColorStop(0, "#fff2c800");
      gradient.addColorStop(0.32, "#fffac61a");
      gradient.addColorStop(0.57, "#181b2855");
      gradient.addColorStop(1, "#10131dd9");
      ctx.fillStyle = gradient;
      ctx.fillRect(0, 0, w, h);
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
    } else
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
        } else if (effect.name === "Balloons" || effect.name === "Love") {
          if (i < 24) {
            const x = p.x * w + 16 * Math.sin(t * 4 + p.angle),
              y = h * (1.4 + p.y * 0.8 - t * (1.2 + p.speed));
            if (effect.name === "Love") {
              ctx.font = 17 + p.r * 2 + "px system-ui";
              ctx.fillStyle = i % 2 ? "#ff496a" : "#f495b6";
              ctx.fillText("♥", x, y);
            } else {
              ctx.beginPath();
              ctx.ellipse(x, y, p.r * 2, p.r * 2.6, 0, 0, 2 * Math.PI);
              ctx.fill();
              ctx.strokeStyle = "#9998";
              ctx.beginPath();
              ctx.moveTo(x, y + p.r * 2.6);
              ctx.quadraticCurveTo(x + 6, y + 25, x, y + 42);
              ctx.stroke();
            }
          }
        } else if (effect.name === "Echo") {
          const progress = Math.max(0, t - p.y * 0.35);
          const x = w / 2 + Math.cos(p.angle) * w * progress * p.speed,
            y = h / 2 + Math.sin(p.angle) * h * progress;
          ctx.font = "13px system-ui";
          const width = Math.min(w * 0.44, ctx.measureText(text).width + 20);
          ctx.globalAlpha *= 0.65 * p.speed;
          ctx.fillStyle = "#007aff";
          ctx.beginPath();
          ctx.roundRect(x - width / 2, y, width, 23, 11);
          ctx.fill();
          ctx.fillStyle = "white";
          ctx.textAlign = "center";
          ctx.fillText(text, x, y + 16, width - 12);
        } else if (effect.name === "Lasers") {
          if (i < 10) {
            ctx.lineWidth = 2;
            ctx.beginPath();
            ctx.moveTo(i % 2 ? w : 0, h * 0.8);
            ctx.lineTo(w * (0.5 + 0.8 * Math.cos(p.angle + t * 2)), h * 0.05);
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
    frame = requestAnimationFrame(draw);
  }
  frame = requestAnimationFrame(draw);
}

function messageEffect(row, li, bubble) {
  const effect = effectFor(row.effect);
  if (!effect || row.withdrawn) return;
  const replay = element(
    "button",
    "message-link",
    effect.name === "Invisible Ink" ? "Reveal invisible ink" : "Replay " + effect.name,
  );
  function play() {
    if (effect.name === "Invisible Ink") {
      revealedInk.add(row.id);
      bubble.removeAttribute("aria-hidden");
      bubble.inert = false;
      bubble.classList.remove("ink-covered");
      replay.textContent = "Replay invisible ink";
    }
    animateEffect(effect, bubble, $("thread"));
  }
  if (effect.name === "Invisible Ink") {
    if (!revealedInk.has(row.id)) {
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
  } else if (!playedEffects.has(row.id) && Math.abs(Date.now() - row.time) < 20000 && !document.hidden) {
    playedEffects.add(row.id);
    requestAnimationFrame(() => {
      if (li.isConnected) play();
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
