// Real localhost service worker with a fictional signed-in server and no OS alerts.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");

(async () => {
  const chat = {id:"friend",name:"Avery",members:["friend"],memberNames:["Avery"]};
  const state = {stage:"ready", handles:["test"], sync:{phase:"idle",devices:[]}};
  let revision = 1, waiting, reads = 0;
  const server = http.createServer((req,res) => {
    const url = new URL(req.url,"http://localhost");
    const json = data => {res.setHeader("Content-Type","application/json");res.end(JSON.stringify(data));};
    switch (url.pathname) {
      case "/api/session": return json(state);
      case "/api/changes":
        if (+url.searchParams.get("since") !== revision) return json({revision});
        waiting = {mode:url.searchParams.get("alerts"), json};
        return;
      case "/api/alert-chat": return json(chat);
      case "/api/chats": return json([]);
      case "/api/messages": reads++; return json([]);
    }
    const file = url.pathname.slice(1) || "index.html";
    if (!/^[\w.-]+\.(html|css|js)$/.test(file) || !fs.existsSync("web/"+file)) {
      res.writeHead(404).end(); return;
    }
    res.setHeader("Content-Type", {".js":"application/javascript",".css":"text/css",".html":"text/html"}[path.extname(file)]);
    res.end(fs.readFileSync("web/"+file));
  });
  await new Promise(resolve => server.listen(0,"127.0.0.1",resolve));
  const origin = "http://127.0.0.1:"+server.address().port;
  const browser = await chromium.launch({executablePath:process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH});
  const context = await browser.newContext({permissions:["notifications"]});
  const page = await context.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on("pageerror",e=>errors.push(e.message));
  const until = async fn => {
    for(let i=0;i<100;i++) {
      if(await fn()) return;
      await new Promise(resolve=>setTimeout(resolve,40));
    }
    throw Error("Timed out: "+fn);
  };
  try {
    await page.goto(origin);
    await page.click("#settings-button");
    assert(!await page.isChecked("#notifications"));
    await page.check("#notifications");
    await until(()=>waiting?.mode==="private");
    const worker = context.serviceWorkers()[0];
    await worker.evaluate(()=>{
      self.shown=[];
      self.registration.showNotification = async (title,options)=>shown.push({title,...options});
      self.registration.getNotifications = async ()=>shown.map(item=>({...item,close(){item.closed=true;}}));
    });
    const send = async id => {
      const next = waiting;
      waiting = null;
      next.json({revision:++revision,alerts:[{id,title:"Avery",body:"Hi"}]});
      await until(()=>waiting);
      await worker.evaluate(()=>pending);
    };
    await send(1);
    assert.equal(await worker.evaluate(()=>shown.length),0);
    await page.check("#notification-previews");
    await until(()=>waiting?.mode==="preview");
    await page.uncheck("#notification-previews");
    await until(()=>waiting?.mode==="private");
    const background = await context.newPage();
    await background.bringToFront();
    // Headless Chromium can keep all tabs focused. Simulate an unfocused OS window.
    await worker.evaluate(()=>{
      const list=self.clients.matchAll.bind(self.clients);
      self.clients.matchAll=async options=>(await list(options)).map(c=>({
        focused:false,visibilityState:"hidden",focus:async()=>{},postMessage:m=>c.postMessage(m)
      }));
    });
    await send(2);
    await send(2);
    await until(async()=>await worker.evaluate(()=>shown.length===1));
    const alert = await worker.evaluate(()=>shown[0]);
    assert.equal(alert.title,"OpenBubbles");
    assert.equal(alert.body,"New message");
    assert.equal(reads,0);
    await worker.evaluate(()=>{
      const event = new Event("notificationclick");
      event.notification={data:shown[0].data,close(){}};
      event.waitUntil=p=>self.clicked=p;
      self.dispatchEvent(event);
      return self.clicked;
    });
    await page.waitForFunction(()=>document.querySelector("#title").textContent==="Avery");
    await page.bringToFront();
    await page.click("#settings-button");
    await page.check("#notification-previews");
    await until(()=>waiting?.mode==="preview");
    await send(3);
    await until(async()=>await worker.evaluate(()=>shown.some(n=>n.body==="Hi" && n.title==="Avery")));
    await page.evaluate(async()=> {
      const call = {id:"fixture-call",phase:"incoming",name:"Avery"};
      await sendAlerts({call},session);
      await sendAlerts({call},session);
    });
    await until(async()=>await worker.evaluate(()=>shown.filter(n=>n.tag==="obweb-call").length===1));
    await page.evaluate(()=>sendAlerts({call:null},session));
    await until(async()=>await worker.evaluate(()=>shown.find(n=>n.tag==="obweb-call").closed));
    await page.uncheck("#notifications");
    await until(async()=>await worker.evaluate(()=>shown.every(n=>n.closed)));
    assert.deepEqual(errors,[]);
    console.log("Notification opt-in, foreground suppression, privacy, deduplication, click, preview and disable checks passed.");
  } finally {
    await browser.close();
    server.closeAllConnections();
    server.close();
  }
})().catch(error=>{console.error(error);process.exitCode=1;});
