// Capture the real web UI with a fictional inbox. Every request stays inside Playwright.
// Run from the repository root. See docs/layouts/README.md for setup.
const { chromium } = require("playwright-core"),
  fs = require("node:fs"),
  sharp = require("sharp");
const dir = "docs/layouts/",
  base = "https://obweb.test",
  now = Date.parse("2026-06-20T09:41:00Z");
const roster = [
  ["Luna Park", "curly-hair", "The board is in the van!"],
  ["Theo Grant", "beard", "Parked by the blue gate"],
  ["Nia Rose", "red-hair", "Hey!"],
  ["Maya Chen", "astronaut", "See you at eight!"],
  ["Beach Club", null, "Nia: Is anyone bringing a spare board?"],
  ["Leo Davis", "fox", "Found a new trail by the lighthouse"],
  ["Sofia Cruz", "crown", "You have to try the cinnamon roll."],
  ["Alex Woods", "bear", "See you tomorrow!"],
  ["Riley Stone", "silver-hair", "The prints are ready"],
  ["Jess Morgan", "unicorn", "Loved your photo"],
  ["Sam Kim", "panda", "That sunset 🌅"],
];
const address = (n) => "mailto:" + n.toLowerCase().split(" ")[0] + "@example.com";
const chats = roster.map(([name, portraitChoice, preview], i) => {
  let memberNames = i === 4 ? ["Nia Rose", "Sam Kim", "Luna Park"] : [name];
  return {
    id: "c" + i,
    name,
    memberNames,
    members: memberNames.map(address),
    portraitChoice,
    preview,
    unread: [2, 5, 8].includes(i),
    time: now - 60000 * [88, 61, 29, 0, 9, 17, 52, 124, 1545, 1700, 1880][i],
    pinned: i < 3,
  };
});
const photo = { name: "Big Sur.png", record: "coast", mime: "image/png", bytes: 86400 };
const me = address("Jamie"),
  rows = [
    ["found", false, "Made a postcard for our trip"],
    ["pic", false, photo.name, { files: [photo], reactions: [{ sender: me, icon: "❤️" }] }],
    ["art", true, "You drew this?! 😍"],
    ["one", false, "Yep, that’s our van on the left!"],
    ["board", true, "Should I bring my board?", { replyCount: 1 }],
    [
      "answer",
      false,
      "Yes! The forecast looks perfect 🏄",
      { parent: "board", quote: "Should I bring my board?", quote_mine: 1, threadCount: 1 },
    ],
    ["snack", true, "I’ll grab coffee on the way ☕", { reactions: [{ sender: "Maya", icon: "👍" }] }],
    ["bye", false, "See you at eight!"],
  ].map(([id, mine, text, extra], i) => ({
    id,
    mine,
    text,
    sender: mine ? me : "Maya",
    status: "delivered",
    time: now - (7 - i) * 61000,
    ...extra,
  }));
const messages = rows.slice().reverse();
const group = [
  ["Luna", "Who’s up for a beach day?"],
  ["Sam", "Count me in!"],
  ["Nia", "Where are we heading?"],
  ["Jamie", "Big Sur. Maya made us a postcard."],
  [
    "Jamie",
    photo.name,
    {
      files: [photo],
      reactions: [
        { sender: "Sam", icon: "❤️" },
        { sender: "Nia", icon: "❤️" },
      ],
    },
  ],
  ["Luna", "I’d frame that 😍"],
  ["Sam", "I’ll pack the sandwiches"],
  ["Nia", "Is anyone bringing a spare board?"],
]
  .map(([sender, text, extra], i) => ({
    id: "g" + i,
    mine: sender === "Jamie",
    text,
    sender,
    status: "delivered",
    time: now - (16 - i) * 60000,
    ...extra,
  }))
  .reverse();
const state = {
  stage: "ready",
  readReceipts: true,
  handles: [me],
  sync: {
    phase: "complete",
    last: new Date(now - 120000).toISOString(),
    library: { conversations: 48, messages: 3812, attachments: 286 },
    devices: [],
  },
};
const contacts = ["Alex Woods", "Alicia Bell", "Alexandra Moss"].map((name) => ({
  name,
  address: address(name),
}));
let coast;
async function shoot(browser, mobile, theme, limited) {
  const size = mobile ? { width: 390, height: 844 } : { width: 1060, height: 800 },
    suffix = (mobile ? "mobile" : "desktop") + "-" + theme;
  const p = await browser.newPage({
    serviceWorkers: "block",
    viewport: size,
    deviceScaleFactor: 2,
    isMobile: mobile,
    hasTouch: mobile,
    colorScheme: theme,
    timezoneId: "UTC",
    locale: "en-US",
  });
  await p.clock.setFixedTime(new Date(now));
  await p.addInitScript(() => {
    let n = 451;
    Math.random = () => (n = (n * 16807) % 2147483647) / 2147483647;
  });
  p.setDefaultTimeout(4000);
  p.on("pageerror", (err) => {
    console.error(err);
    process.exitCode = 1;
  });
  let authed = false;
  await p.route("**/*", async (route) => {
    const req = route.request(),
      url = new URL(req.url()),
      path = url.pathname;
    if (url.origin !== base || path.includes("..")) return route.abort();
    if (!path.startsWith("/api/")) {
      const file = "web/" + (path.slice(1) || "index.html");
      return fs.existsSync(file) ? route.fulfill({ path: file }) : route.fulfill({ status: 404 });
    }
    let json;
    if (path === "/api/session") {
      if (req.headers().authorization === "Bearer demo") authed = true;
      if (!authed) return route.fulfill({ status: 401, json: { error: "Unlock" } });
      json = state;
    } else if (path === "/api/changes") {
      return;
    } else if (path === "/api/chats") json = chats;
    else if (path === "/api/messages") json = url.searchParams.get("chat") === "c4" ? group : messages;
    else if (path === "/api/attachment") return route.fulfill({ body: coast, contentType: "image/png" });
    else if (path === "/api/contacts") json = contacts;
    else if (path === "/api/thread") json = rows.filter((x) => ["board", "answer"].includes(x.id));
    else if (path === "/api/library") json = url.searchParams.get("kind") === "photo" ? [photo] : [];
    else if (path === "/api/search")
      json = {
        chats: [chats[4]],
        messages: [
          { id: "plan", chat_id: "c3", time: now - 900000, preview: "Beach day on Saturday?" },
          { id: "info", chat_id: "c2", time: now - 7200000, preview: "Meet by the beach at eight." },
          { id: "car", chat_id: "c5", time: now - 86400000, preview: "The beach road is open!" },
        ],
        threads: { c3: chats[3], c2: chats[2], c5: chats[5] },
        more: false,
      };
    else if (path === "/api/signal") json = { ok: true };
    else {
      console.error(path);
      return route.abort();
    }
    return route.fulfill({ json });
  });
  const $ = (id) => p.locator("#" + id),
    click = (id) => $(id).click(),
    press = () => p.keyboard.press("Escape"),
    row = (id) => p.locator('[data-message-id="' + id + '"] .bubble').first();
  async function snap(name, live = false) {
    await p.mouse.move(2, 2);
    await p.evaluate(() => {
      if (!document.activeElement.closest("#attach-menu") && document.activeElement.tagName === "BUTTON")
        document.activeElement.blur();
    });
    if (!live)
      await p.evaluate(async () => {
        await document.fonts.ready;
        await Promise.all([...document.images].map((i) => i.decode().catch(() => {})));
        await Promise.all(
          document
            .getAnimations()
            .filter((a) => a.effect.getTiming().iterations === 1)
            .map((a) => a.finished.catch(() => {})),
        );
      });
    if (name === "apps" && !(await $("attach-menu").isVisible())) throw new Error("Attachment menu closed");
    const b = await p.screenshot({ caret: "hide" });
    await sharp(b)
      .webp({ quality: 96, effort: 3 })
      .toFile(dir + name + "-" + suffix + ".webp");
  }
  await p.goto(base);
  await $("key").waitFor();
  if (!limited) await snap("sign-in");
  await $("key").fill("demo");
  await p.locator("#pair-form button").click();
  await p.locator(".chat[data-chat=c3]").waitFor();
  if (mobile) await snap("inbox");
  await p.locator(".chat[data-chat=c3]").click();
  await p.locator("#messages .media-preview.ready img").waitFor();
  await snap("conversation");
  await row("pic").dispatchEvent("contextmenu");
  await snap("tapbacks");
  await press();
  if (limited) {
    await p.close();
    return;
  }
  await row("pic").locator("img").click();
  await snap("viewer");
  await press();
  await p.locator("#messages .message-link").first().click();
  await p.locator("#thread-rows li").first().waitFor();
  await snap("thread");
  await press();
  await row("bye").dispatchEvent("contextmenu");
  await p.getByRole("button", { name: "Reply", exact: true }).click();
  await $("draft").fill("I’ll bring the mugs");
  await snap("reply");
  await $("draft").fill("");
  await click("clear-reply");
  await row("snack").dispatchEvent("contextmenu");
  await p.getByRole("button", { name: "Edit", exact: true }).click();
  await snap("edit");
  await press();
  await click("attach");
  await $("attach-menu").waitFor();
  await snap("apps");
  await press();
  await click("emojis");
  await snap("emoji");
  await press();
  await click("mic");
  await snap("audio");
  await press();
  await click("attach");
  await p.locator("[data-action=photos]").click();
  await p.locator("#library-grid img").first().waitFor();
  await p.locator(".library-item").first().click();
  await p.locator("#file-previews img").waitFor();
  await snap("attachment");
  await press();
  await $("draft").fill("We got the campsite!");
  await click("attach");
  await p.locator("[data-action=effect]").click();
  await snap("bubbles");
  await click("text-tab");
  await snap("text");
  await click("screen-tab");
  await p.getByRole("button", { name: "Confetti", exact: true }).click();
  await p.waitForTimeout(700);
  await snap("effects", true);
  await press();
  await $("draft").fill("");
  await click("info");
  await snap("details");
  await click("edit-portrait");
  await snap("portraits");
  await press();
  await click("shared-photos");
  await p.locator("#library-grid img").first().waitFor();
  await snap("shared");
  await press();
  await press();
  await click("video-call");
  await snap("facetime");
  await press();
  await p.evaluate(() =>
    updateCall({ id: "example", phase: "incoming", name: active.name, contact: active, guests: [] }),
  );
  await snap("incoming");
  await p.evaluate(() =>
    updateCall({
      id: "example",
      phase: "connected",
      name: active.name,
      contact: active,
      connectedAt: Date.now() - 92000,
      guests: [{ id: "local", name: "Jamie" }],
      link: "https://facetime.apple.com/join#example",
    }),
  );
  await snap("admission");
  await click("call-collapse");
  await p.evaluate(() => updateCall({ ...currentCall, guests: [] }));
  await snap("minimized");
  await p.evaluate(() => resetCall());
  if (mobile) await click("back");
  await click("settings-button");
  await $("account-handles").getByText("jamie@example.com").waitFor();
  await snap("settings");
  await press();
  await click("manage-pins");
  await snap("pins");
  await click("manage-pins");
  await click("new-chat");
  await $("address").fill("Al");
  await p.locator("[role=option]").first().waitFor();
  await snap("compose");
  await click("cancel");
  await $("search").fill("beach");
  await p.locator("#chats mark").first().waitFor();
  await snap("search");
  await $("search").press("Escape");
  await p.locator(".chat[data-chat=c3]").waitFor();
  await p.locator(".chat[data-chat=c4]").click();
  await p.locator("[data-message-id=g4] img").waitFor();
  await snap("group-chat");
  await click("info");
  await snap("group");
  console.log(suffix, "complete");
  await p.close();
}
(async () => {
  coast = await sharp("docs/art/coast.svg").png().toBuffer();
  fs.mkdirSync(dir, { recursive: true });
  const b = await chromium.launch({ executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH });
  try {
    await Promise.all([
      shoot(b, false, "light", false),
      shoot(b, true, "dark", false),
      shoot(b, false, "dark", true),
      shoot(b, true, "light", true),
    ]);
  } finally {
    await b.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
