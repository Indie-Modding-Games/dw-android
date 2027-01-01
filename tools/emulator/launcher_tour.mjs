// Walks the launcher's screens on a device through its WebView's debugging port and takes the
// device's own screenshot of each, bars included.
//
// Usage: node launcher_tour.mjs <serial> <package> <out folder> <prefix> [<earlier prefix>]
// Writes <prefix>-<screen>.png and tour.json (per screen: what overflows and buttons under 44 px).
// <earlier prefix> is a tour made with a smaller text on the phone: this one wants the same page, never
// started again, with its text grown.
import { execFileSync } from "node:child_process";
import { readFileSync, existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [serial, packageName, out, prefix, earlier] = process.argv.slice(2);
if (!prefix) {
  console.error("usage: launcher_tour.mjs <serial> <package> <out folder> <prefix> [<earlier prefix>]");
  process.exit(2);
}

const START_MS = 60_000;
const POLL_MS = 500;
const SETTLE_MS = 1_200;
const CALL_MS = 30_000;
const LOOK_MS = 5_000;
const ADB_MS = 30_000;
const TEXT_GROWS = 1.2;
const SHOT_BYTES = 64 * 1024 * 1024;
const MIN_TARGET = 44;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const adb = (...args) => execFileSync("adb", ["-s", serial, ...args], { encoding: "utf8", timeout: ADB_MS }).trim();

function shoot(name) {
  const png = execFileSync("adb", ["-s", serial, "exec-out", "screencap", "-p"], { maxBuffer: SHOT_BYTES, timeout: ADB_MS });
  writeFileSync(join(out, `${prefix}-${name}.png`), png);
}

async function until(what, check) {
  const end = Date.now() + START_MS;
  let last = "";
  while (Date.now() < end) {
    try {
      const value = await check();
      if (value) return value;
    } catch (error) {
      last = error.message;
    }
    await sleep(POLL_MS);
  }
  throw new Error(`timed out waiting for ${what} ${last}`);
}

class PageGone extends Error {}

async function connect(url) {
  const socket = new WebSocket(url);
  const pending = new Map();
  let next = 0;
  let gone = false;
  const lose = () => {
    gone = true;
    for (const { reject } of pending.values()) reject(new PageGone("the page went away"));
    pending.clear();
  };
  await new Promise((resolve, reject) => {
    const fail = () => {
      reject(new PageGone("the WebView refused the connection"));
      socket.close();
    };
    socket.onopen = resolve;
    socket.onerror = fail;
    socket.onclose = fail;
    setTimeout(() => socket.readyState === WebSocket.CONNECTING && fail(), LOOK_MS).unref();
  });
  socket.onclose = lose;
  socket.onerror = lose;
  socket.onmessage = ({ data }) => {
    const { id, result, error } = JSON.parse(data);
    const call = pending.get(id);
    pending.delete(id);
    // The protocol's own errors are about the page being replaced; the script's come in the result.
    if (error) call?.reject(new PageGone(error.message));
    else call?.resolve(result);
  };
  const run = async (expression, limit = CALL_MS) => {
    if (gone) throw new PageGone("the page went away");
    const answer = new Promise((resolve, reject) => {
      const id = ++next;
      pending.set(id, { resolve, reject });
      setTimeout(() => reject(new PageGone("the page did not answer")), limit).unref();
      socket.send(JSON.stringify({ id, method: "Runtime.evaluate", params: { expression, returnByValue: true, awaitPromise: true } }));
    });
    const { result, exceptionDetails } = await answer;
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  };
  return { run, close: () => socket.close() };
}

// Android opens the port by itself on the emulator's userdebug images, whatever the app says.
let forwarded = null;
function devtools() {
  const pid = adb("shell", "pidof", packageName).split(" ")[0];
  if (forwarded?.pid !== pid) {
    forwarded = { pid, port: adb("forward", "tcp:0", `localabstract:webview_devtools_remote_${pid}`) };
  }
  return forwarded.port;
}

const LOOK = `({ born: performance.timeOrigin, ready: Boolean(document.getElementById("homeTitle")?.textContent) })`;
const HOME = `document.querySelector('#sidebar .side-item[data-view="home"]').click()`;
const TEXT_HEIGHT = `(() => { const text = document.createRange(); text.selectNodeContents(document.getElementById("homeTitle")); return text.getClientRects()[0]?.height ?? 0; })()`;

// A recreated activity can leave its old page listed, so every page is asked and the newest wins.
let seen = [];
async function newestPage(after = 0) {
  const port = devtools();
  const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`, { signal: AbortSignal.timeout(LOOK_MS) })).json();
  seen = [];
  let best = null;
  for (const { type, id, url, webSocketDebuggerUrl } of targets) {
    if (type !== "page") continue;
    let page;
    try {
      page = await connect(webSocketDebuggerUrl);
      const look = await page.run(LOOK, LOOK_MS);
      seen.push({ id, url, ...look });
      if (look.ready && look.born > after && look.born > (best?.born ?? 0)) {
        best?.page.close();
        best = { page, born: look.born };
        continue;
      }
    } catch (error) {
      seen.push({ id, url, error: error.message });
    }
    page?.close();
  }
  return best;
}

const NAV = `[...document.querySelectorAll("#rail button")].filter((b) => b.offsetParent !== null && !b.closest("#morePanel"))`;
// The phone's bar keeps the main sections and puts the others behind this button.
const MORE = "moreButton";
const MORE_ENTRIES = `[...document.querySelectorAll("#morePanel button")]`;
const MEASURE = `(() => {
  const seen = (node) => node.checkVisibility() && node.getBoundingClientRect().width > 0;
  const name = (node) => (node.id ? "#" + node.id : node.className.toString().split(" ")[0]) + " " + node.textContent.trim().slice(0, 30);
  const wide = document.documentElement.scrollWidth - innerWidth;
  const buttons = [...document.querySelectorAll("button, a, input, select, [role=switch]")].filter(seen);
  return {
    width: innerWidth, height: innerHeight, ratio: devicePixelRatio, overflow: wide > 1 ? wide : 0,
    outside: buttons.filter((b) => { const r = b.getBoundingClientRect(); return r.left < -1 || r.right > innerWidth + 1; }).map(name),
    small: buttons.filter((b) => { const r = b.getBoundingClientRect(); return r.width < ${MIN_TARGET} - 0.5 || r.height < ${MIN_TARGET} - 0.5; }).map(name),
  };
})()`;
const CLOSE = `document.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close())`;

// The name is the section's: the entries of More have none of their own.
const open = (button, other) => `(() => { const b = ${button}; if (!b) return ""; b.click(); return b.dataset.view || b.id || document.body.dataset.view || "${other}"; })()`;

async function tour(before) {
  const { page, born } = await until("the launcher's page", () => newestPage());
  const report = { born, text: 0, system: null, screens: {} };
  const visit = async (button, other) => {
    const name = await page.run(open(button, other));
    if (!name || name === "home") return name;
    await sleep(SETTLE_MS);
    shoot(name);
    report.screens[name] = await page.run(MEASURE);
    return name;
  };
  try {
    // A page that was kept is still at the section the earlier tour ended in.
    await page.run(HOME);
    await sleep(SETTLE_MS);
    report.system = await page.run(`window.__TAURI__.core.invoke("check_system", { again: true })`);
    shoot("home");
    report.text = await page.run(TEXT_HEIGHT);
    if (before && before.born !== born) throw new Error("the new text size started the page again");
    if (before && report.text < before.text * TEXT_GROWS) throw new Error(`the text stayed at ${report.text} px, it was ${before.text}`);
    report.screens.home = await page.run(MEASURE);
    const buttons = await page.run(`${NAV}.length`);
    for (let index = 0; index < buttons; ++index) {
      if ((await visit(`${NAV}[${index}]`, `item${index}`)) === MORE) {
        const entries = await page.run(`${MORE_ENTRIES}.length`);
        if (!entries) throw new Error("More opens nothing");
        for (let entry = 0; entry < entries; ++entry) {
          if (entry > 0) await page.run(open(`document.getElementById("${MORE}")`, MORE));
          await visit(`${MORE_ENTRIES}[${entry}]`, `more${entry}`);
        }
      }
      await page.run(CLOSE);
    }
  } finally {
    page.close();
  }
  const newer = await newestPage(born);
  newer?.page.close();
  if (newer) throw new PageGone("a newer page took its place");
  return report;
}

const file = join(out, "tour.json");
const all = existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : {};
let report;
try {
  report = await tour(earlier && all[earlier]);
} catch (error) {
  report = { error: error.message, pages: seen };
}
if (forwarded) {
  try {
    adb("forward", "--remove", `tcp:${forwarded.port}`);
  } catch (error) {
    console.warn(`launcher_tour: ${error.message}`);
  }
}

all[prefix] = report;
writeFileSync(file, `${JSON.stringify(all, null, 2)}\n`);
if (report.error) {
  console.error(`launcher_tour: ${report.error}`);
  process.exit(1);
}
console.log(`${Object.keys(report.screens).length} screens, graphics ${report.system?.graphics?.graphics ?? "unknown"}`);
