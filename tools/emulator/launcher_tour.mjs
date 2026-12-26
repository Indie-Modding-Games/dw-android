// Walks the launcher's screens on a device through its WebView's debugging port and takes the
// device's own screenshot of each, bars included.
//
// Usage: node launcher_tour.mjs <serial> <package> <out folder> <prefix>
// Writes <prefix>-<screen>.png and tour.json (per screen: what overflows and buttons under 44 px).
import { execFileSync } from "node:child_process";
import { readFileSync, existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [serial, packageName, out, prefix] = process.argv.slice(2);
if (!prefix) {
  console.error("usage: launcher_tour.mjs <serial> <package> <out folder> <prefix>");
  process.exit(2);
}

const START_MS = 60_000;
const POLL_MS = 500;
const SETTLE_MS = 1_200;
const CALL_MS = 30_000;
const SHOT_BYTES = 64 * 1024 * 1024;
const MIN_TARGET = 44;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const adb = (...args) => execFileSync("adb", ["-s", serial, ...args], { encoding: "utf8" }).trim();

function shoot(name) {
  const png = execFileSync("adb", ["-s", serial, "exec-out", "screencap", "-p"], { maxBuffer: SHOT_BYTES });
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

// Android opens the port by itself on the emulator's userdebug images, whatever the app says.
async function webView() {
  const pid = adb("shell", "pidof", packageName).split(" ")[0];
  const port = adb("forward", "tcp:0", `localabstract:webview_devtools_remote_${pid}`);
  const pages = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const page = pages.find((each) => each.type === "page");
  return page && { port, url: page.webSocketDebuggerUrl };
}

async function connect(url) {
  const socket = new WebSocket(url);
  await new Promise((resolve, reject) => {
    socket.onopen = resolve;
    socket.onerror = () => reject(new Error("the WebView refused the connection"));
  });
  const pending = new Map();
  let next = 0;
  socket.onmessage = ({ data }) => {
    const { id, result, error } = JSON.parse(data);
    const call = pending.get(id);
    pending.delete(id);
    if (error) call?.reject(new Error(error.message));
    else call?.resolve(result);
  };
  const run = async (expression) => {
    const answer = new Promise((resolve, reject) => {
      const id = ++next;
      pending.set(id, { resolve, reject });
      setTimeout(() => reject(new Error("the page did not answer")), CALL_MS).unref();
      socket.send(JSON.stringify({ id, method: "Runtime.evaluate", params: { expression, returnByValue: true, awaitPromise: true } }));
    });
    const { result, exceptionDetails } = await answer;
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  };
  return { run, close: () => socket.close() };
}

const NAV = `[...document.querySelectorAll("#rail button")].filter((b) => b.offsetParent !== null)`;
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

const report = { screens: {}, system: null };
let page;
let port;
try {
  const view = await until("the launcher's WebView", webView);
  port = view.port;
  page = await connect(view.url);
  await until("the launcher's page", () => page.run(`Boolean(document.getElementById("homeTitle")?.textContent)`));
  await sleep(SETTLE_MS);
  report.system = await page.run(`window.__TAURI__.core.invoke("check_system", { again: true })`);
  shoot("home");
  report.screens.home = await page.run(MEASURE);
  const buttons = await page.run(`${NAV}.length`);
  for (let index = 0; index < buttons; ++index) {
    const name = await page.run(`(() => { const b = ${NAV}[${index}]; if (!b) return ""; b.click(); return b.dataset.view || b.id || "item${index}"; })()`);
    if (!name || name === "home") continue;
    await sleep(SETTLE_MS);
    shoot(name);
    report.screens[name] = await page.run(MEASURE);
    await page.run(CLOSE);
  }
} catch (error) {
  report.error = error.message;
} finally {
  page?.close();
  if (port) adb("forward", "--remove", `tcp:${port}`);
}

const file = join(out, "tour.json");
const all = existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : {};
all[prefix] = report;
writeFileSync(file, `${JSON.stringify(all, null, 2)}\n`);
if (report.error) {
  console.error(`launcher_tour: ${report.error}`);
  process.exit(1);
}
console.log(`${Object.keys(report.screens).length} screens, graphics ${report.system?.graphics?.graphics ?? "unknown"}`);
