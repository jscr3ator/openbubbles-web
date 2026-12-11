// Run with playwright-core and a Chromium executable. Every API call stays in the fixture.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");

async function check(browser, mobile) {
  const page = await browser.newPage({
    viewport: mobile ? { width: 390, height: 844 } : { width: 980, height: 680 },
    colorScheme: mobile ? "dark" : "light",
    isMobile: mobile,
    hasTouch: mobile,
    reducedMotion: mobile ? "reduce" : "no-preference",
  });
  page.setDefaultTimeout(7000);
  await page.context().grantPermissions(["microphone"], { origin: "https://obweb.test" });
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  const people = [
    "Ariel Lane",
    "Armando Gray",
    "Zoe Chen",
    "Rock Stars",
    "Anna Lisa",
    "Eden Frost",
    "Lauren Ulrick",
    "Justin Bell",
  ];
  const now = Date.now(),
    chats = people.map((name, i) => ({
      id: "c" + i,
      name,
      members: [name],
      memberNames: [name],
      pinned: i < 5,
      preview: "See you tomorrow",
      time: now - 60000 * i,
    }));
  const ink = "com.apple.MobileSMS.expressivesend.invisibleink",
    confetti = "com.apple.messages.effect.CKConfettiEffect";
  const messages = [
    {
      id: "reply",
      mine: true,
      text: "That's awesome!",
      parent: "dog",
      quote: "I got a new dog",
      quote_sender: "Armando",
      quote_mine: 0,
      threadCount: 1,
      time: now,
      status: "delivered",
    },
    { id: "ink", mine: false, effect: ink, text: "Surprise gift", sender: "Armando", time: now - 30000 },
    { id: "dog", mine: false, text: "I got a new dog", sender: "Armando", replyCount: 1, time: now - 60000 },
    { id: "party", mine: true, text: "Hey Armando!", effect: confetti, sender: "Owner", time: now - 120000 },
  ];
  let sends = [],
    actions = [],
    callActions = [],
    files = [],
    failSend = false;
  await page.route("**/*", async (route) => {
    const req = route.request(),
      url = new URL(req.url());
    assert.equal(url.origin, "https://obweb.test");
    if (!url.pathname.startsWith("/api/")) {
      const name = url.pathname.slice(1) || "index.html";
      const types = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript" };
      if (!types[path.extname(name)]) return route.fulfill({ status: 404 });
      return route.fulfill({
        contentType: types[path.extname(name)],
        body: await fs.readFile(path.join(__dirname, "../web", name)),
      });
    }
    assert.equal(req.headers().authorization, "Bearer fixture");
    const chat = chats.find((c) => c.id === url.searchParams.get("chat"));
    let result;
    switch (url.pathname) {
      case "/api/session":
        result = { stage: "ready", handles: ["me"], sync: { phase: "idle", devices: [] } };
        break;
      case "/api/chats":
        result = chats;
        break;
      case "/api/pin":
        chat.pinned = req.postDataJSON().pinned;
        result = { pinned: chat.pinned };
        break;
      case "/api/messages":
        if (req.method() === "GET") result = messages;
        else if (failSend) return route.fulfill({ status: 503, json: { error: "Test send unavailable" } });
        else {
          sends.push(req.postDataJSON());
          result = { queued: true };
        }
        break;
      case "/api/files":
        files.push({ kind: url.searchParams.get("kind"), bytes: req.postDataBuffer().length });
        result = { queued: true };
        break;
      case "/api/changes":
        if (url.searchParams.has("since")) return;
        result = { revision: 1 };
        break;
      case "/api/thread":
        result = [messages[2], messages[0]];
        break;
      case "/api/action":
        actions.push(req.postDataJSON());
        result = { submitted: true };
        break;
      case "/api/call": {
        const { action } = req.postDataJSON();
        callActions.push(action);
        result = {
          call:
            action === "start"
              ? {
                  id: "room",
                  name: chat.name,
                  phase: "connected",
                  link: "https://facetime.apple.com/join#fixture",
                  guests: [{ id: "guest", name: "Me" }],
                }
              : null,
        };
        break;
      }
      case "/api/gifs":
        result = {
          rows: [
            {
              record: "commons:1",
              name: "cat.gif",
              mime: "image/gif",
              source: "https://commons.wikimedia.org/wiki/File:Cat.gif",
            },
          ],
          next: null,
        };
        break;
      case "/api/gif":
        return route.fulfill({
          contentType: "image/gif",
          body: Buffer.from("R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==", "base64"),
        });
      case "/api/signal":
        result = { ok: true };
        break;
      case "/api/library":
        result = [];
        break;
      default:
        throw Error("Unexpected API " + url.pathname);
    }
    return route.fulfill({ json: result });
  });
  await page.goto("https://obweb.test");
  const at = (id) => page.locator("#" + id);
  await at("key").fill("fixture");
  await at("pair-form").getByRole("button").click();
  await at("manage-pins").click();
  await page.getByRole("button", { name: "Pin Eden Frost", exact: true }).click();
  await page.getByRole("button", { name: "Unpin Eden Frost", exact: true }).waitFor();
  await at("manage-pins").click();
  assert.equal(await page.locator(".pinned-chats .chat").count(), 6);
  await page.getByRole("button", { name: "Armando Gray", exact: true }).click();
  const row = (id) => page.locator('#messages [data-message-id="' + id + '"]');
  await row("ink").getByRole("button", { name: "Reveal message", exact: true }).click();
  assert.equal(await row("ink").locator(".ink-covered").count(), 0);
  await row("dog").getByRole("button", { name: "1 Reply" }).click();
  await at("thread-rows").locator("li").nth(1).waitFor();
  assert.equal(await at("thread-rows").locator("li").count(), 2);
  await at("thread-reply").click();
  assert.equal(await at("reply-preview").textContent(), "I got a new dog");
  await at("draft").fill("Celebrate");
  if (mobile) {
    await at("send").dispatchEvent("contextmenu");
  } else {
    await at("send").hover();
    await page.mouse.down();
    await at("effect-picker").waitFor();
    await page.mouse.up();
    assert.equal(sends.length, 0);
  }
  await at("effect-picker").waitFor();
  for (const tab of ["bubble-tab", "screen-tab"]) {
    await at(tab).click();
    const options = at("effect-options").getByRole("button");
    const names = await options.allTextContents();
    assert.equal(names.length, tab === "bubble-tab" ? 4 : 9);
    for (const name of names) {
      await options.filter({ hasText: new RegExp("^" + name + "$") }).click();
      assert.equal(
        await at("effect-stage").locator("canvas").count(),
        tab === "screen-tab" && !mobile ? 1 : 0,
      );
    }
  }
  await at("effect-options").getByText("Confetti", { exact: true }).click();
  await at("effect-apply").click();
  failSend = true;
  await at("send").click();
  await at("status")
    .getByText(/Test send unavailable/)
    .waitFor();
  assert.equal(await at("change-effect").textContent(), "Confetti");
  assert.equal(await at("draft").inputValue(), "Celebrate");
  failSend = false;
  await at("send").click();
  await at("chosen-effect").waitFor({ state: "hidden" });
  assert.deepEqual(sends, [{ text: "Celebrate", parent: "dog", effect: confetti }]);
  await row("dog").locator(".bubble").dispatchEvent("contextmenu");
  await at("tapbacks").getByRole("button", { name: "Add ❤️" }).click();
  await at("message-sheet").waitFor({ state: "hidden" });
  assert.deepEqual(actions, [{ id: "dog", action: "react", icon: "❤️", enabled: true }]);
  await row("reply").locator(".bubble").dispatchEvent("contextmenu");
  await at("message-actions").getByRole("button", { name: "Edit", exact: true }).click();
  await at("edit-body").fill("Edited text");
  await at("edit-save").click();
  await at("message-sheet").waitFor({ state: "hidden" });
  await row("reply").locator(".bubble").dispatchEvent("contextmenu");
  page.once("dialog", (dialog) => dialog.accept());
  await at("message-actions").getByRole("button", { name: "Undo Send", exact: true }).click();
  await at("message-sheet").waitFor({ state: "hidden" });
  assert.deepEqual(actions.slice(1), [
    { id: "reply", action: "edit", text: "Edited text" },
    { id: "reply", action: "unsend" },
  ]);
  await at("video-call").click();
  assert.deepEqual(callActions, []);
  await at("call-sheet").getByRole("button", { name: "Call", exact: true }).click();
  await at("call-sheet").getByRole("link", { name: "Join in FaceTime" }).waitFor();
  assert.deepEqual(callActions, ["start"]);
  await at("call-sheet").getByRole("button", { name: "End call" }).click();
  await at("call-sheet").waitFor({ state: "hidden" });
  assert.deepEqual(callActions, ["start", "end"]);
  await at("attach").click();
  await at("attach-menu").getByRole("menuitem", { name: "#images" }).click();
  await at("library-search").fill("cat");
  await at("library-grid").getByRole("button", { name: "cat.gif" }).click();
  await at("file-sheet")
    .getByText(/cat.gif/)
    .waitFor();
  await at("file-sheet").getByRole("button", { name: "Cancel" }).click();
  await at("attach").click();
  assert.equal(await at("attach-menu").getByRole("menuitem").count(), 6);
  if (process.env.OBWEB_SCREENSHOTS)
    await page.locator("#status").waitFor({ state: "hidden", timeout: 10000 });
  if (process.env.OBWEB_SCREENSHOTS)
    await page.screenshot({
      path: path.join(process.env.OBWEB_SCREENSHOTS, "messages-" + (mobile ? "mobile" : "desktop") + ".png"),
    });
  await at("attach-menu").getByRole("menuitem", { name: "Stickers" }).click();
  await at("library-search").fill("party");
  await at("library-grid").getByRole("button", { name: "party popper" }).click();
  await at("file-sheet").waitFor();
  assert.match(await at("file-description").textContent(), /party popper.png/);
  await at("file-send").click();
  await at("file-sheet").waitFor({ state: "hidden" });
  await at("mic").click();
  await at("voice-record").click();
  await at("voice-record").getByText("Stop", { exact: true }).waitFor();
  await page.waitForTimeout(650);
  await at("voice-record").click();
  await at("voice-preview").waitFor();
  await at("voice-use").click();
  await at("file-sheet")
    .getByText(/Audio Message/)
    .waitFor();
  await at("file-send").click();
  await at("file-sheet").waitFor({ state: "hidden" });
  assert.deepEqual(
    files.map((f) => f.kind),
    ["sticker", "voice"],
  );
  assert(files.every((f) => f.bytes > 0));
  await at("emojis").click();
  await at("library-grid").getByRole("button", { name: "blue heart" }).click();
  assert.equal(await at("draft").inputValue(), "💙");
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  assert.deepEqual(errors, []);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({
    args: ["--use-fake-device-for-media-stream"],
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  });
  try {
    await check(browser, false);
    await check(browser, true);
    console.log("Desktop and mobile inbox checks passed.");
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
