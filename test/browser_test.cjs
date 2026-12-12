// Run with playwright-core and a Chromium executable. Every API call stays in the fixture.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");

async function check(browser, mobile) {
  const page = await browser.newPage({
    viewport: mobile ? { width: 390, height: 844 } : { width: 760, height: 555 },
    colorScheme: mobile ? "dark" : "light",
    isMobile: mobile,
    hasTouch: mobile,
    reducedMotion: mobile ? "reduce" : "no-preference",
  });
  page.setDefaultTimeout(7000);
  await page.context().grantPermissions(["microphone"], { origin: "https://obweb.test" });
  const errors = [];
  await page.context().route("https://facetime.apple.com/**", route =>
    route.fulfill({contentType:"text/html", body:"<title>Apple join fixture</title>"}));
  const snapshot = async name => {
    if (!process.env.OBWEB_SCREENSHOTS) return;
    await page.evaluate(() => Promise.all(document.getAnimations()
      .filter(a => a.effect.getTiming().iterations === 1).map(a => a.finished.catch(() => {}))));
    await page.screenshot({path:path.join(process.env.OBWEB_SCREENSHOTS, name + (mobile ? "-mobile.png" : "-desktop.png"))});
  };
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
    "Jordan" + " Very Long Contact Name".repeat(7),
  ];
  const now = Date.now(),
    chats = people.map((name, i) => ({
      id: "c" + i,
      name,
      members: [name],
      memberNames: [name],
      pinned: i < 5,
      portraitChoice: ["curly-hair", "beard", "red-hair", null, "unicorn", "astronaut", "silver-hair", "crown"][i],
      preview: ["Thanks! I can be there by 9:00.", "I'd love to hear how it went. Call me when you have a chance.", "See you at the park!"][i-6] || "See you tomorrow",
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
    failSend = false, failFile = true, delaySend;
  let waitingForChange, revision = 1, replies = [], holdReaction, photoPreview;
  let rechecks = 0, signedIn = false, logins = 0, unavailable = false;
  const syncState = {phase:"complete", unmatched:2, last:new Date(now).toISOString(), library:{conversations:9,messages:124,attachments:12},devices:[]};
  await page.route("**/*", async (route) => {
    const req = route.request(),
      url = new URL(req.url());
    assert.equal(url.origin, "https://obweb.test");
    if (!url.pathname.startsWith("/api/")) {
      const name = url.pathname.slice(1) || "index.html";
      const types = {
        ".html": "text/html",
        ".css": "text/css",
        ".js": "text/javascript",
        ".png": "image/png",
        ".woff2": "font/woff2",
      };
      if (!types[path.extname(name)]) return route.fulfill({ status: 404 });
      return route.fulfill({
        contentType: types[path.extname(name)],
        body: await fs.readFile(path.join(__dirname, "../web", name)),
      });
    }
    assert.equal(req.headers()["x-obweb"], "1");
    if (req.headers().authorization) {
      assert.equal(url.pathname, "/api/session");
      assert.equal(req.method(), "POST");
      assert.equal(req.headers().authorization, "Bearer fixture");
      signedIn = true;
      logins++;
    }
    if (!signedIn) return route.fulfill({status:401,json:{error:"Enter the access key for this server."}});
    const chat = chats.find((c) => c.id === url.searchParams.get("chat"));
    let result;
    switch (url.pathname) {
      case "/api/session":
        if (unavailable) return route.fulfill({status:503,json:{error:"Temporarily offline"}});
        if (req.method() === "DELETE") {
          signedIn = false;
          return route.fulfill({json:{signedIn:false}});
        }
        result = { stage: "ready", handles: ["me"], sync: syncState };
        break;
      case "/api/sync":
        assert.deepEqual(req.postDataJSON(), {recheck:true});
        rechecks++;
        result = syncState;
        break;
      case "/api/chats":
        result = chats;
        break;
      case "/api/contacts":
        result = [
          {name:"Jordan Park", address:"mailto:" + "j".repeat(64) + "@example.com"},
          {name:people[8],address:"tel:+15555550123"},
        ];
        break;
      case "/api/search":
        result = {
          chats: [],
          messages: [{ id: "archived", chat_id: "c6", time: now - 86400000, preview: "the blue umbrella" }],
          threads: { c6: chats[6] },
          more: false,
        };
        break;
      case "/api/unmatched":
        result = [
          {id:"lost",sender:"Ren",text:"Found this",time:now,files:[]},
          {id:"hidden",mine:true,text:"Hidden message",effect:ink,time:now,files:[]}
        ].filter(row => row.text.includes(url.searchParams.get("q")));
        break;
      case "/api/contact-name": {
        const {address,name} = req.postDataJSON();
        assert.equal(address,chat.members[0]);
        chat.localNames = [name];
        chat.name = chat.memberNames[0] = name || chat.members[0];
        result = {saved:true};
        break;
      }
      case "/api/locate":
        assert.equal(url.searchParams.get("id"), "archived");
        result = { offset: 50 };
        break;
      case "/api/pin":
        chat.pinned = req.postDataJSON().pinned;
        result = { pinned: chat.pinned };
        break;
      case "/api/move-pin": {
        chats.splice(chats.indexOf(chat), 1);
        const index = chats.findIndex(item => item.id === req.postDataJSON().before);
        assert(index >= 0);
        chats.splice(index, 0, chat);
        result = { moved: true };
        break;
      }
      case "/api/messages":
        if (req.method() === "GET")
          result =
            url.searchParams.get("offset") === "50"
              ? [
                  {
                    id: "archived",
                    text: "the blue umbrella",
                    mine: false,
                    sender: "Lauren",
                    time: now - 86400000,
                  },
                ]
              : messages;
        else if (delaySend) return delaySend(route);
        else if (failSend) return route.fulfill({ status: 503, json: { error: "Test send unavailable" } });
        else {
          sends.push(req.postDataJSON());
          result = { queued: true };
        }
        break;
      case "/api/files":
        if (failFile && url.searchParams.get("name")==="second.png") {
          failFile = false;
          return route.fulfill({status:503,json:{error:"Temporary upload failure"}});
        }
        files.push({ kind: url.searchParams.get("kind"), bytes: req.postDataBuffer().length, name:url.searchParams.get("name") });
        result = { queued: true };
        break;
      case "/api/changes":
        if (Number(url.searchParams.get("since")) === revision) {
          waitingForChange = route;
          return;
        }
        result = { revision };
        break;
      case "/api/thread":
        result = [messages[2], messages[0], ...replies];
        break;
      case "/api/group-name":
        chat.name = chat.group_name = req.postDataJSON().name;
        result = {group_name:chat.group_name};
        break;
      case "/api/action": {
        const action = req.postDataJSON();
        actions.push(action);
        if (action.action === "react") {
          if (holdReaction && !await holdReaction)
            return route.fulfill({status:502,json:{error:"iMessage could not deliver this action."}});
          messages.find(m => m.id === action.id).reactions = action.enabled
            ? [{sender:"me",icon:action.icon,part:action.part}] : [];
        }
        result = { submitted: true };
        break;
      }
      case "/api/call": {
        const { action, guest } = req.postDataJSON();
        if (action === "admit") assert.equal(guest,"guest");
        callActions.push(action);
        result = {
          call:
            action !== "end"
              ? {
                  id: "room",
                  name: chat.name,
                  contact: chat,
                  connectedAt: now - 65000,
                  phase: "connected",
                  link: "https://facetime.apple.com/join#fixture",
                  guests: action === "start" ? [{ id: "guest", name: "Me" }] : [],
                }
              : null,
        };
        break;
      }
      case "/api/gifs":
        result = {
          rows: [
            {
              record: "tenor:1",
              name: "cat.gif",
              mime: "image/gif",
              source: "https://tenor.com/view/cat-gif-1",
            },
          ],
          next: null,
        };
        break;
      case "/api/attachment":
        if (url.searchParams.get("id") === "photo")
          return route.fulfill({contentType:"image/jpeg",body:photoPreview});
        // fall through
      case "/api/gif":
        if (url.pathname === "/api/gif") assert.equal(url.searchParams.get("id"),"tenor:1");
      case "/api/portrait":
        if (req.method() === "POST") {
          const choice =
            req.headers()["content-type"] === "image/jpeg" ? "uploaded-photo" : req.postDataJSON().choice;
          chat.portraitChoice = choice === "automatic" ? null : choice;
          result = { portraitChoice: chat.portraitChoice };
          break;
        }
        return route.fulfill({
          contentType: "image/gif",
          body: Buffer.from("R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==", "base64"),
        });
      case "/api/signal":
        result = { ok: true };
        break;
      case "/api/library":
        result = url.searchParams.get("chat") === "c0" ? ({
          photo:[{record:"local-image", name:"Shared.gif", mime:"image/gif"}],
          video:[{record:"clip", name:"Clip.mov", mime:"video/quicktime", time:now}],
          file:[{record:"notes", name:"Notes.pdf", mime:"application/pdf", time:now}]
        })[url.searchParams.get("kind")] || [] : [];
        break;
      default:
        throw Error("Unexpected API " + url.pathname);
    }
    return route.fulfill({ json: result });
  });
  await page.goto("https://obweb.test");
  const at = (id) => page.locator("#" + id);
  const untilSent = () => page.waitForFunction(() => sending.size === 0);
  await at("key-help").locator("summary").click();
  assert.match(await at("key-help").innerText(), /docker compose exec -T inbox cat \/data\/access-key/);
  await at("key-help").locator("summary").click();
  await at("key").fill("fixture");
  await at("pair-form").getByRole("button").click();
  await at("settings-button").click();
  await at("connect-device").locator("summary").click();
  assert.equal(await at("device-value").innerText(), "https://obweb.test");
  assert(await at("local-setup").isHidden());
  assert(await at("connect-device").evaluate(el => el.scrollWidth <= el.clientWidth));
  await at("connect-device").locator("summary").click();
  await at("sync-library").getByText(/124 messages/).waitFor();
  await at("unmatched-open").click();
  await at("unmatched-rows").getByText("Found this").waitFor();
  assert.equal(await at("unmatched-rows").getByText("Hidden message").count(),0);
  await at("unmatched-rows").getByRole("button",{name:"Reveal invisible ink"}).click();
  await at("unmatched-rows").getByText("Hidden message").waitFor();
  await at("unmatched-search").fill("Found");
  await at("unmatched-rows").getByText("Hidden message").waitFor({state:"detached"});
  await at("unmatched-sheet").getByRole("button",{name:"Close unmatched messages"}).click();
  await Promise.all([page.waitForResponse(res => res.url().endsWith("/api/sync")), at("sync-recheck").click()]);
  assert.equal(rechecks,1);
  await at("settings").getByRole("button",{name:"Close settings"}).click();
  const fits = async id => assert(await at(id).evaluate(el => el.scrollWidth <= el.clientWidth), id + " has horizontal overflow");
  async function checkList() {
    await fits("chats");
    assert(await at("chats").evaluate(list => {
      const rows = [...list.querySelectorAll(".chat:not(.pinned)")];
      const edge = rows[0].querySelector(".list-time").getBoundingClientRect().right;
      return !list.scrollLeft && rows.every(row => {
        const time = row.querySelector(".list-time").getBoundingClientRect();
        const pin = row.parentElement.querySelector(":scope > .row-pin");
        const limit = pin ? pin.getBoundingClientRect().left : list.getBoundingClientRect().right;
        return Math.abs(time.right - edge) < 1 && time.right <= limit &&
          row.querySelector(".chat-name").getBoundingClientRect().right <= time.left &&
          row.querySelector(".avatar").getBoundingClientRect().left >= list.getBoundingClientRect().left;
      });
    }), "Names, timestamps, avatars and pin controls stay within their columns");
  }
  await checkList();
  await at("new-chat").click();
  await at("address").fill("Jordan");
  await at("contact-choices").getByRole("option").nth(1).waitFor();
  await fits("contact-choices");
  await fits("recipient");
  await snapshot("contact-picker");
  await at("address").press("ArrowDown");
  await at("address").press("Enter");
  await at("recipients").getByRole("button",{name:/@example.com/}).waitFor();
  await at("address").fill("Jordan");
  await at("contact-choices").getByRole("option").click();
  assert.equal(await at("recipients").getByRole("button").count(),2);
  await fits("recipients");
  await fits("recipient");
  await at("cancel").click();
  await at("manage-pins").click();
  await checkList();
  await page.getByRole("button", { name: "Pin Eden Frost", exact: true }).click();
  await page.getByRole("button", { name: "Unpin Eden Frost", exact: true }).waitFor();
  await at("manage-pins").click();
  assert.equal(await page.locator(".pinned-chats .chat").count(), 6);
  await page.waitForFunction(() => {
    const portraits = [...document.querySelectorAll(".pinned .avatar > img")];
    return portraits.length === 6 && portraits.every((img) => img.naturalWidth > 0);
  });
  if (!mobile) {
    const temporary = page.locator('.chat[data-chat="c6"]');
    await temporary.dragTo(page.locator(".pinned-chats"));
    await page.locator('.pinned-chats .chat[data-chat="c6"]').waitFor();
    await temporary.click({button:"right"});
    await at("pin-menu-action").click();
    await page.locator('.chat:not(.pinned)[data-chat="c6"]').waitFor();
    const second = page.locator('.pinned-chats .chat[data-chat="c1"]');
    await second.press("Alt+ArrowLeft");
    await page.locator('.pinned-chats .chat:first-child[data-chat="c1"]').waitFor();
    await second.press("Alt+ArrowRight");
    await page.locator('.pinned-chats .chat:first-child[data-chat="c0"]').waitFor();
  }
  await page.getByRole("button", { name: "Armando Gray", exact: true }).click();
  const row = (id) => page.locator('#messages [data-message-id="' + id + '"]');
  await row("ink").getByRole("button", { name: "Reveal message", exact: true }).click();
  assert.equal(await row("ink").locator(".ink-covered").count(), 0);
  await row("dog").getByRole("button", { name: "1 Reply" }).click();
  await at("thread-rows").locator("li").nth(1).waitFor();
  assert.equal(await at("thread-rows").locator("li").count(), 2);
  assert(waitingForChange);
  const puppy = {record:"puppy", name:"Puppy.gif", mime:"image/gif"};
  replies.push({id:"next-reply", text:"What breed?", parent:"dog", time:now, sender:"Lauren", effect:confetti, files:[puppy]});
  messages[2].files = [puppy];
  await waitingForChange.fulfill({json:{revision:++revision}});
  await at("thread-rows").getByText("What breed?", {exact:false}).last().waitFor();
  await at("thread-rows").getByRole("button",{name:"Replay Confetti"}).click();
  if (!mobile) await at("thread-sheet").locator(".screen-effect").waitFor();
  const attachment = at("thread-rows").locator('[data-message-id="next-reply"] [data-record="puppy"]');
  if (mobile) await attachment.click();
  await attachment.getByRole("img", {name:"Puppy.gif"}).waitFor();
  await attachment.click();
  await at("media-viewer").getByRole("button", {name:"Close image"}).click();
  assert.equal(await row("dog").locator('[data-record="puppy"]').count(), 1);
  delete messages[2].files;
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
      if (tab === "screen-tab" && !mobile) {
        await page.waitForFunction(() => {
          const canvas = document.querySelector("#effect-stage canvas");
          if (!canvas) return false;
          const rgba = canvas.getContext("2d").getImageData(0, 0, canvas.width, canvas.height).data;
          return rgba.some((value, index) => index % 4 === 3 && value > 40);
        }, undefined, {timeout:2400});
      }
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
  await untilSent();
  assert.deepEqual(sends, [{ text: "Celebrate", parent: "dog", effect: confetti }]);
  await row("dog").locator(".bubble").dispatchEvent("contextmenu");
  assert.equal(await at("tapbacks").getByRole("button").count(),7);
  assert.equal(await at("tapbacks").evaluate(node => getComputedStyle(node).animationName), mobile ? "none" : "lift");
  await snapshot("tapback");
  await page.mouse.click(3,3);
  await at("message-sheet").waitFor({state:"hidden"});
  await row("dog").locator(".bubble").dispatchEvent("contextmenu");
  let confirmReaction;
  holdReaction = new Promise(resolve => { confirmReaction = resolve; });
  await at("tapbacks").getByRole("button", { name: "Add ❤️" }).click();
  await at("message-sheet").waitFor({ state: "hidden" });
  await row("dog").locator(".reaction-badge.pending").waitFor();
  await row("dog").locator(".bubble").dispatchEvent("contextmenu");
  assert(await at("message-sheet").isHidden());
  messages[2].replyCount++;
  await page.evaluate(() => loadHistory());
  await row("dog").locator(".reaction-badge.pending").waitFor();
  await row("reply").locator(".bubble").dispatchEvent("contextmenu");
  await at("tapbacks").waitFor();
  assert.deepEqual(actions, [{ id: "dog", action: "react", icon: "❤️", enabled: true }]);
  messages[2].replyCount--;
  confirmReaction(true);
  holdReaction = null;
  await row("dog").locator(".reaction-badge.own.added:not(.pending)").waitFor();
  assert(await at("message-sheet").isVisible());
  await page.keyboard.press("Escape");
  await row("dog").locator(".reaction-badge").click();
  assert.equal(await at("tapbacks").getByRole("button",{name:"Remove ❤️"}).getAttribute("aria-pressed"),"true");
  await page.keyboard.press("Escape");
  await at("message-sheet").waitFor({state:"hidden"});
  messages.unshift({id:"fresh",time:Date.now(),sender:"Armando",text:"Hello!"});
  await page.evaluate(() => loadHistory());
  assert.equal(await row("fresh").locator(".arriving").count(),1);
  assert.equal(await row("dog").locator(".reaction-badge.added").count(),0);
  messages.shift();
  await page.evaluate(() => loadHistory());
  await row("reply").locator(".bubble").dispatchEvent("contextmenu");
  await snapshot("tapback-outgoing");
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
  await snapshot("facetime");
  const [child] = await Promise.all([page.waitForEvent("popup"),
    at("call-sheet").getByRole("button", { name: "Call", exact: true }).click()]);
  await child.waitForURL("https://facetime.apple.com/join#fixture");
  assert(await child.evaluate(() => window.opener === null));
  await at("call-sheet").getByRole("link", { name: "Show FaceTime" }).waitFor();
  assert.deepEqual(callActions, ["start"]);
  await snapshot("facetime-guest");
  await at("call-collapse").click();
  await at("call-bar").getByText(/1 request to join/).waitFor();
  await at("draft").fill("Still texting");
  await at("call-bar").click();
  await at("call-guests").getByRole("button",{name:"Admit"}).click();
  await at("call-guests").getByRole("button",{name:"Admit"}).waitFor({state:"hidden"});
  assert.match(await at("call-time").textContent(),/^\d\d:\d\d$/);
  await at("call-collapse").click();
  await snapshot("facetime-minimized");
  await at("call-bar").click();
  await at("call-sheet").getByRole("button", { name: "End call" }).click();
  await at("call-sheet").waitFor({ state: "hidden" });
  await at("status").getByText(/Close the FaceTime window/).waitFor();
  await child.close();
  assert.deepEqual(callActions, ["start", "admit", "end"]);
  assert.equal(await at("draft").inputValue(),"Still texting");
  await at("draft").fill("");
  await waitingForChange.fulfill({json:{revision:++revision,call:{
    id:"room", name:chats[1].name, contact:chats[1], phase:"incoming",guests:[],
    link:"https://facetime.apple.com.invalid/join#fixture"
  }}});
  await at("call-sheet").getByText("Incoming FaceTime").waitFor();
  assert.equal(await at("call-sheet").getByRole("link").count(),0);
  if (mobile) {
    await page.evaluate(() => {window.open = () => null;});
    await at("call-sheet").getByRole("button",{name:"Answer"}).click();
    await at("call-sheet").getByRole("link",{name:"Join in FaceTime"}).waitFor();
    await at("call-sheet").getByRole("button",{name:"End call"}).click();
    assert.deepEqual(callActions.slice(-2), ["accept","end"]);
  } else await at("call-sheet").getByRole("button",{name:"Decline"}).click();
  await at("call-bar").waitFor({state:"hidden"});
  assert.equal(await page.title(),"OpenBubbles · Web inbox");
  await at("attach").click();
  await at("attach-menu").getByRole("menuitem", { name: "#images" }).click();
  assert.equal(await at("library-search").getAttribute("placeholder"),"Search Tenor GIFs");
  await at("library-grid").locator(mobile ? "canvas" : "img").first().waitFor();
  await fits("library-grid");
  await Promise.all([page.waitForRequest(r=>r.url().includes("q=Laughing")),at("gif-quick").getByText("Laughing").click()]);
  await Promise.all([page.waitForRequest(r=>r.url().includes("q=cat")), at("library-search").fill("cat")]);
  await at("library-grid").getByRole("link",{name:/View on Tenor/}).waitFor();
  await at("library-grid").getByRole("button", { name: "cat.gif" }).click();
  await at("file-sheet")
    .getByText(/cat.gif/)
    .waitFor();
  await at("file-sheet").getByRole("button", { name: "Cancel" }).click();
  await at("attach").click();
  assert.equal(await at("attach-menu").getByRole("menuitem").count(), mobile ? 6 : 4);
  await page.evaluate(() => document.fonts.ready);
  assert(await page.evaluate(() => [...document.fonts].some(f => f.family.includes("Inbox Inter") && f.status === "loaded")));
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
  await at("draft").fill("Go 🎉 now");
  await at("draft").evaluate((d) => d.setSelectionRange(3, 5));
  await at("send").dispatchEvent("contextmenu");
  await at("text-tab").click();
  const styles = at("effect-options").getByRole("button");
  assert.equal(await styles.count(), 12);
  for (const label of ["Big", "Small", "Shake", "Nod", "Explode", "Ripple", "Bloom", "Jitter"]) {
    await styles.filter({ hasText: new RegExp("^" + label + "$") }).click();
    const sample = at("effect-sample").locator(".text-" + label.toLowerCase());
    assert.equal(await sample.textContent(), "🎉");
    assert.equal(
      await sample.evaluate((s) => getComputedStyle(s).animationName),
      mobile ? "none" : "word-" + label.toLowerCase(),
    );
  }
  await at("effect-apply").click();
  await at("format-preview").locator(".text-jitter").waitFor();
  await at("draft").evaluate((draft) => draft.setSelectionRange(draft.value.length, draft.value.length));
  await page.keyboard.insertText("!");
  assert.equal(await at("draft").inputValue(), "Go 🎉 now!");
  await at("send").click();
  await at("format-bar").waitFor({ state: "hidden" });
  await untilSent();
  assert.deepEqual(sends.at(-1), { text: "Go 🎉 now!", spans: [{ start: 3, end: 5, styles: ["jitter"] }] });
  await at("draft").fill("Happy birthday!!!");
  await at("change-effect").getByText("Balloons").waitFor();
  await at("change-effect").click();
  await at("effect-send").click();
  await at("chosen-effect").waitFor({state:"hidden"});
  await untilSent();
  assert.deepEqual(sends.at(-1), {text:"Happy birthday!!!", effect:"com.apple.messages.effect.CKHappyBirthdayEffect"});
  await at("draft").fill("Pew Pew!");
  await at("change-effect").getByText("Lasers").waitFor();
  await at("remove-effect").click();
  await at("send").click();
  await at("send").waitFor({state:"hidden"});
  await untilSent();
  assert.deepEqual(sends.at(-1), {text:"Pew Pew!"});
  const field = at("draft");
  const initialHeight = await field.evaluate(d=>d.clientHeight);
  await field.fill("a".repeat(8000));
  assert(await field.evaluate((d, height)=>{
    const css = getComputedStyle(d);
    return d.clientHeight > height && d.clientHeight <= height + 4 * parseFloat(css.lineHeight) + 1 &&
      d.scrollHeight > d.clientHeight && d.scrollWidth <= d.clientWidth;
  }, initialHeight), "Wrapped drafts grow to five lines then scroll internally");
  await fits("composer");
  for (const success of [true, false]) {
    const pending = new Promise(resolve=>{delaySend=resolve;});
    await field.fill("Earlier message");
    await at("send").click();
    const route = await pending;
    delaySend = null;
    assert.equal(await field.inputValue(), "");
    assert.equal(await field.evaluate(d=>d.clientHeight),initialHeight);
    await field.fill("Next message");
    await route.fulfill(success ? {json:{queued:true}} : {status:503,json:{error:"Slow send failed"}});
    await page.waitForFunction(()=>!document.querySelector("#send").disabled);
    assert.equal(await field.inputValue(),"Next message");
    if (!success) {
      await at("recover-draft").click();
      assert.equal(await field.inputValue(),"Earlier message");
      await field.fill("");
      await at("recover-draft").click();
      assert.equal(await field.inputValue(),"Next message");
      assert(await at("recover-draft").isHidden());
    }
  }
  await at("draft").fill("Congratulations on the show!");
  assert(await at("chosen-effect").isHidden());
  await at("draft").fill("");
  await at("attach").click();
  await at("attach-menu").getByRole("menuitem", {name:"Photos",exact:true}).click();
  const chooser = page.waitForEvent("filechooser");
  await at("library-file").click();
  await (await chooser).setFiles({name:"note.txt",mimeType:"text/plain",buffer:Buffer.from("photo gallery file picker")});
  await at("file-sheet").getByText(/note.txt/).waitFor();
  await at("file-sheet").getByRole("button", {name:"Cancel"}).click();
  const png = (await fs.readFile(path.join(__dirname,"../web/portraits/fox.png"))).toString("base64");
  const transfer = (type, names) => page.evaluate(({type,names,png}) => {
    const data = new DataTransfer();
    if (names === "link") data.setData("text/uri-list","https://example.invalid/image.png");
    else if (names) for (const name of names) {
      data.items.add(new File([Uint8Array.from(atob(png), c=>c.charCodeAt(0))],name,{type:"image/png"}));
    } else data.setData("text/html",'<img src="data:image/png;base64,'+png+'">');
    const opts = {bubbles:true,cancelable:true};
    const event = type === "paste" ? new ClipboardEvent(type,{...opts,clipboardData:data}) :
      new DragEvent(type,{...opts,dataTransfer:data});
    return !document.getElementById("history").dispatchEvent(event);
  },{type,names,png});
  assert(await transfer("paste",["first.png"]));
  await page.waitForFunction(()=>document.querySelector("#file-previews img")?.naturalWidth > 0);
  await snapshot("photo-preview");
  await at("file-sheet").getByRole("button",{name:"Cancel"}).click();
  assert(await transfer("paste",null));
  await at("file-previews").getByRole("img").waitFor();
  await page.keyboard.press("Escape");
  assert(await transfer("drop",["first.png","second.png","extra.png"]));
  await at("file-previews").getByRole("button",{name:"Remove extra.png"}).click();
  await at("file-send").click();
  await at("file-error").getByText(/Temporary upload failure/).waitFor();
  assert.equal(await at("file-previews").getByRole("img").count(),1);
  await at("file-send").click();
  await at("file-sheet").waitFor({state:"hidden"});
  assert.deepEqual(files.slice(2).map(file=>file.name),["first.png","second.png"]);
  assert(await transfer("drop","link"));
  await at("status").getByText(/Only a link/).waitFor();
  assert(await at("file-sheet").isHidden());
  const composite = {
    id: "composite",
    text: "One wave",
    sender: "Ariel",
    time: now - 180000,
    parts: [
      { part: 0, runs: [{ text: "One" }] },
      { part: 12, runs: [{ text: "wave", styles: ["ripple"] }] },
    ],
  };
  messages.push(composite,{id:"emoji-only",sender:"Ariel",time:now-200000,text:"👩🏽‍💻 💙"});
  Object.assign(chats[3], {
    members: ["band1@example.com", "band2@example.com"],
    memberNames: ["Alex", "Remy"],
    groupPhoto: "fixture-group",
  });
  for (const chat of chats) chat.pinned = false;
  unavailable = true;
  await page.reload();
  await at("retry-session").waitFor();
  assert(await at("key").isHidden());
  unavailable = false;
  await at("retry-session").click();
  const firstRow = page.locator('.chat[data-chat="c0"]');
  await firstRow.waitFor();
  assert.equal(logins, 1);
  await firstRow.press("Shift+F10");
  await at("pin-menu-action").getByText("Pin conversation").click();
  await page.locator('.pinned-chats .chat[data-chat="c0"]').waitFor();
  await firstRow.dispatchEvent("contextmenu");
  await at("pin-menu-action").getByText("Unpin conversation").click();
  await page.getByRole("button", { name: "Add a pin", exact: true }).click();
  await page.locator('.chat[data-chat="c3"] .avatar > img').waitFor();
  await page.getByRole("button", { name: "Pin Ariel Lane", exact: true }).click();
  await page.getByRole("button", { name: "Unpin Ariel Lane", exact: true }).waitFor();
  await at("manage-pins").click();
  await page.getByRole("button", { name: "Ariel Lane", exact: true }).click();
  const part = row("composite").and(page.locator('[data-part="12"]'));
  await part.waitFor();
  await row("emoji-only").locator(".emoji-only").waitFor();
  const gesture = {pointerId:3,pointerType:"touch",isPrimary:true,clientY:50};
  const line = part.locator(".bubble-line");
  await fits("history");
  assert.equal(await page.locator(".message-more").count(),0);
  async function holdMessage(target) {
    await target.scrollIntoViewIfNeeded();
    const box = await target.boundingBox();
    const x = box.x + box.width / 2, y = box.y + box.height / 2;
    if (mobile) {
      const cdp = await page.context().newCDPSession(page);
      await cdp.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[{x,y}]});
      await at("tapbacks").waitFor();
      await cdp.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});
      await cdp.detach();
    } else {
      await page.mouse.move(x,y);
      await page.mouse.down();
      await at("tapbacks").waitFor();
      await page.mouse.up();
    }
  }
  await holdMessage(part.locator(".bubble"));
  await at("action-text").getByText("wave").waitFor();
  await page.keyboard.press("Escape");
  await line.dispatchEvent("pointerdown",{...gesture,clientX:170});
  await line.dispatchEvent("pointercancel",gesture);
  await page.waitForTimeout(500);
  assert(await at("message-sheet").isHidden());
  await line.dispatchEvent("pointerdown",{...gesture,clientX:170});
  await line.dispatchEvent("pointermove",{...gesture,clientX:70});
  await part.locator(".message-time").waitFor();
  await fits("history");
  assert(await at("messages").evaluate(list => [...list.querySelectorAll(".message-time")].every(time =>
    time.getBoundingClientRect().right <= list.getBoundingClientRect().right + 1)));
  await line.dispatchEvent("pointerup",{...gesture,clientX:70});
  await part.locator(".message-time").waitFor({state:"hidden"});
  const letters = part.locator(".effect-letter");
  assert.equal(await letters.count(), 4);
  await part.getByRole("button", { name: "Replay text effect", exact: true }).click();
  assert.equal(
    await letters.first().evaluate((el) => getComputedStyle(el).animationName),
    mobile ? "none" : "word-wave",
  );
  await part.locator(".bubble").dblclick();
  await at("message-actions").getByRole("button",{name:"Copy"}).waitFor();
  await at("tapbacks").getByRole("button", { name: "Add 👍" }).click();
  await at("message-sheet").waitFor({ state: "hidden" });
  await part.locator(".reaction-badge.own:not(.pending) .like").waitFor();
  assert.deepEqual(actions.at(-1), { id: "composite", part: 12, action: "react", icon: "👍", enabled: true });
  await part.locator(".bubble").dispatchEvent("contextmenu");
  await at("tapbacks").getByRole("button", { name: "Choose emoji Tapback" }).click();
  await at("library-search").fill("👩🏽‍💻");
  await at("library-grid").getByRole("button", { name: "👩🏽‍💻", exact: true }).click();
  await at("message-sheet").waitFor({ state: "hidden" });
  await part.locator(".reaction-badge.own:not(.pending)").getByText("👩🏽‍💻").waitFor();
  assert.deepEqual(actions.at(-1), { id: "composite", part: 12, action: "react", icon: "👩🏽‍💻", enabled: true });
  await part.locator(".bubble").dispatchEvent("contextmenu");
  await at("message-actions").getByRole("button", { name: "Reply", exact: true }).click();
  assert.equal(await at("reply-preview").textContent(), "wave");
  await at("draft").fill("Reply to wave");
  await at("send").click();
  await at("reply-bar").waitFor({ state: "hidden" });
  await untilSent();
  assert.deepEqual(sends.at(-1), { text: "Reply to wave", parent: "composite", part: 12 });
  await at("info").click();
  await at("members").getByRole("button",{name:/Edit name/}).click();
  await at("contact-name").fill("Avery");
  await at("contact-save").click();
  await at("detail-name").getByText("Avery").waitFor();
  await at("members").getByRole("button",{name:"Edit name for Avery"}).click();
  await at("contact-name").clear();
  await at("contact-save").click();
  await at("detail-name").getByText("Ariel Lane").waitFor();
  await at("shared-photos").click();
  await at("library-grid").getByRole("button", {name:"Shared.gif"}).click();
  await at("media-viewer").waitFor();
  assert.equal(await at("media-title").textContent(), "Shared.gif");
  assert(await at("media-large").evaluate(img => img.naturalWidth > 0));
  await at("media-viewer").getByRole("button", {name:"Close image"}).click();
  await at("shared-kinds").getByRole("button", {name:"Videos"}).click();
  await at("library-grid").getByRole("button", {name:"Play video"}).waitFor();
  await at("shared-kinds").getByRole("button", {name:"Files"}).click();
  const download = page.waitForEvent("download");
  await at("library-grid").getByRole("button", {name:"Notes.pdf"}).click();
  assert.equal((await download).suggestedFilename(), "Notes.pdf");
  await at("library-sheet").getByRole("button", {name:"Close library"}).click();
  await at("edit-portrait").click();
  await page.waitForFunction(() => {
    const images = [...document.querySelectorAll("#portrait-grid img")];
    return images.length === 15 && images.every(img => img.naturalWidth > 0);
  });
  await at("portrait-grid").getByRole("button", { name: "Unicorn", exact: true }).click();
  await at("portrait-sheet").waitFor({ state: "hidden" });
  assert.match(await at("detail-avatar").locator("img").getAttribute("src"), /portraits\/unicorn.png/);
  await at("edit-portrait").click();
  await at("portrait-file").setInputFiles(path.join(__dirname, "../web/portraits/fox.png"));
  await at("portrait-sheet").waitFor({ state: "hidden" });
  assert.equal(chats[0].portraitChoice, "uploaded-photo");
  await page.waitForFunction(() => {
    const img = document.querySelector("#detail-avatar > img");
    return img?.src.startsWith("blob:") && img.naturalWidth > 0 && !img.parentNode.classList.contains("illustrated");
  });
  await at("details").getByRole("button", { name: "Close details" }).click();
  if (mobile) await at("back").click();
  await at("search").fill("umbrella");
  await at("chats").locator("mark").getByText("umbrella").click();
  await row("archived").and(page.locator(".highlight")).waitFor();
  assert.equal(await at("title").textContent(), "Lauren Ulrick");
  await at("latest").click();
  await row("dog").waitFor();
  if (mobile) await at("back").click();
  await at("search").press("Escape");
  await at("chats").locator(".pinned-chats").waitFor();
  await page.locator('.chat[data-chat="c3"]').click();
  await at("info").click();
  await at("rename-group").click();
  await at("group-name").fill("Weekend band");
  await at("save-group-name").click();
  await at("detail-name").getByText("Weekend band").waitFor();
  assert.equal(chats[3].group_name, "Weekend band");
  await at("details").getByRole("button", {name:"Close details"}).click();
  assert.equal(await at("title").textContent(), "Weekend band");
  photoPreview = Buffer.from(await page.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 800;
    canvas.height = 500;
    const ctx = canvas.getContext("2d");
    const gradient = ctx.createLinearGradient(0,0,800,500);
    gradient.addColorStop(0,"#5434b0");
    gradient.addColorStop(1,"#fb9b70");
    ctx.fillStyle = gradient;
    ctx.fillRect(0,0,800,500);
    return canvas.toDataURL("image/jpeg").split(",")[1];
  }), "base64");
  const file = {name:"IMG_1234.HEIC",mime:"image/heic",record:"photo"};
  messages.unshift({id:"photo",time:Date.now(),sender:"Alex",files:[file],
    parts:[{part:2,runs:[{file:file.record,name:file.name}]}]});
  await page.evaluate(() => loadHistory(0,true));
  const photo = row("photo").locator("img");
  await photo.waitFor();
  assert(await photo.evaluate(img => img.clientWidth === img.parentElement.clientWidth &&
    img.clientWidth === img.closest(".bubble-line").clientWidth), "Photo and Tapback share the same edge");
  await holdMessage(photo);
  assert(await at("media-viewer").isHidden());
  await at("action-text").locator("img").waitFor();
  await snapshot("tapback-photo");
  await fits("message-sheet");
  assert.equal(await at("action-text").textContent(),"");
  assert(await at("message-sheet").evaluate(el => el.scrollHeight <= el.clientHeight));
  for (const image of [photo, at("action-text").locator("img")])
    assert(await image.evaluate(img => Math.abs(img.clientWidth / img.clientHeight - 1.6) < .02));
  await page.keyboard.press("Escape");
  messages[0].effect = ink;
  await page.evaluate(() => loadHistory());
  await row("photo").locator(".message-actions-key").evaluate(button => button.click());
  assert.equal(await at("action-text").textContent(),"Invisible ink");
  assert.equal(await at("action-text").locator("img").count(),0);
  await page.keyboard.press("Escape");
  holdReaction = new Promise(resolve => { confirmReaction = resolve; });
  await row("dog").locator(".reaction-badge").click();
  await at("tapbacks").getByRole("button",{name:"Remove ❤️"}).click();
  await row("dog").locator(".pending.removing").waitFor();
  confirmReaction(false);
  await at("status").getByText(/could not deliver/).waitFor();
  assert(await row("dog").locator(".reaction-badge.own .heart").isVisible());
  assert.equal(await row("dog").locator(".pending").count(),0);
  assert.deepEqual(actions.at(-1), {id:"dog",action:"react",icon:"❤️",enabled:false});
  if (mobile) await at("back").click();
  await at("settings-button").click();
  unavailable = true;
  await at("disconnect").click();
  await at("logout-error").getByText(/Couldn’t log out/).waitFor();
  assert(signedIn);
  unavailable = false;
  await at("settings").getByRole("button",{name:"Log Out"}).click();
  await at("key").waitFor();
  assert.equal(await at("messages").locator("li").count(),0);
  assert.equal(signedIn,false);
  await page.reload();
  await at("key").waitFor();
  assert.equal(await at("key").inputValue(),"");
  assert.equal(await at("pair-error").textContent(),"");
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
