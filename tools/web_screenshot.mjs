// Headless-Chrome screenshot check for the exported web build.
// usage: node tools/web_screenshot.mjs <url> <out.png> <waitMs> [port]
const url = process.argv[2] || "http://127.0.0.1:8765/";
const out = process.argv[3] || "/tmp/gb_web.png";
const waitMs = parseInt(process.argv[4] || "20000", 10);
const port = process.argv[5] || "9222";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const info = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
const ws = new WebSocket(info.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
const logs = [];
ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
  } else if (msg.method === "Runtime.consoleAPICalled") {
    logs.push(`[console.${msg.params.type}] ` + msg.params.args.map((a) => a.value ?? a.description ?? "").join(" "));
  } else if (msg.method === "Runtime.exceptionThrown") {
    logs.push("[exception] " + (msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text));
  }
};
const send = (method, params = {}, sessionId) => new Promise((res) => {
  const mid = ++id;
  pending.set(mid, res);
  ws.send(JSON.stringify({ id: mid, method, params, sessionId }));
});
await new Promise((res) => (ws.onopen = res));
const { result: { targetId } } = await send("Target.createTarget", { url: "about:blank" });
const { result: { sessionId } } = await send("Target.attachToTarget", { targetId, flatten: true });
await send("Runtime.enable", {}, sessionId);
await send("Page.enable", {}, sessionId);
await send("Page.navigate", { url }, sessionId);
await sleep(waitMs);
const shot = await send("Page.captureScreenshot", { format: "png" }, sessionId);
const fs = await import("node:fs");
fs.writeFileSync(out, Buffer.from(shot.result.data, "base64"));
console.log("saved", out, fs.statSync(out).size, "bytes");
console.log(logs.slice(-25).join("\n"));
ws.close();
process.exit(0);
