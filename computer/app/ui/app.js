// ReThink for Computers' iPhone setup window: linking (with the code the dashboard hands over, or one typed in), the
// iPhone's first connection, its backups, then its checks.
"use strict";

const T = window.__TAURI__;
// Opened outside the app (to look at the pages), a stand-in answers: app.js?screen=home and so on.
const invoke = T ? T.core.invoke : fake;
const listen = T ? T.event.listen : async () => {};
const page = document.getElementById("page");

function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else if (k === "class") e.className = v;
    else if (k === "html") e.innerHTML = v;
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (const k of kids.flat()) if (k !== null && k !== undefined && k !== false) e.append(k.nodeType ? k : String(k));
  return e;
}

const ICONS = {
  phone: '<rect x="6.5" y="2" width="11" height="20" rx="3"/><path d="M10.5 5h3"/>',
  link: '<path d="M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7"/><path d="M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7"/>',
  lock: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  check: '<path d="M20 6 9 17l-5-5"/>',
  wifi: '<path d="M5 12.5a10 10 0 0 1 14 0"/><path d="M8.5 16a5 5 0 0 1 7 0"/><path d="M2 9a15 15 0 0 1 20 0"/><path d="M12 19.5h.01"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  image: '<rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-5-5L5 21"/>',
  power: '<path d="M12 2v10"/><path d="M18.4 6.6a9 9 0 1 1-12.8 0"/>',
};
const icon = (name, size = 22) => h("span", { html: `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${ICONS[name]}</svg>` }).firstChild;

function ago(secs) {
  if (!secs) return "never";
  const d = Math.max(0, Date.now() / 1000 - secs);
  if (d < 90) return "just now";
  if (d < 3600) return `${Math.round(d / 60)} minutes ago`;
  if (d < 86400) { const n = Math.round(d / 3600); return `${n} hour${n === 1 ? "" : "s"} ago`; }
  const n = Math.round(d / 86400);
  return `${n} day${n === 1 ? "" : "s"} ago`;
}

function when(secs) {
  const d = secs - Date.now() / 1000;
  if (d < 90) return "soon";
  if (d < 3600) return `in ${Math.round(d / 60)} minutes`;
  const n = Math.round(d / 3600);
  return `in about ${n} hour${n === 1 ? "" : "s"}`;
}

const STAGES = { finding: "Looking for the iPhone…", "backing-up": "Backing up the iPhone…", reading: "Reading messages…", sending: "Telling ReThink…" };

let state = null;
let timer = null;

async function refresh() {
  state = await invoke("status");
  render();
}

let shown = null;
function render() {
  clearTimeout(timer);
  page.replaceChildren();
  ({ link, approve, connect, backups, home })[state.screen]();
  // A new step fades in; the window opening, or the same step drawn again, stays still.
  if (shown && shown !== state.screen) page.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 180, easing: "ease-out" });
  shown = state.screen;
}

function title(iconName, text, sub) {
  return h("div", { class: "hero" }, h("div", { class: "mark" }, icon(iconName, 34)), h("h1", {}, text), sub ? h("p", { class: "subtitle" }, sub) : null);
}

/** A button that shows it's working, and the error under it if it fails. */
function action(label, run, cls = "btn") {
  const err = h("div", { class: "error", role: "alert" });
  const b = h("button", { class: cls, onclick: async () => {
    b.disabled = true;
    err.textContent = "";
    const was = b.textContent;
    b.textContent = "Working…";
    try { await run(err); } catch (e) { err.textContent = e?.message || String(e); }
    b.disabled = false;
    if (b.textContent === "Working…") b.textContent = was;
  } }, label);
  return [b, err];
}

// ---- 1. the parent's code ------------------------------------------------------------------------------------------

function link() {
  const input = h("input", { inputmode: "numeric", maxlength: "6", "aria-label": "6-digit code", autocomplete: "one-time-code" });
  const cells = Array.from({ length: 6 }, () => h("div", { class: "cell", "aria-hidden": "true" }));
  const [go, err] = action("Link This Computer", async () => {
    await invoke("claim", { code: input.value });
    await refresh();
  });
  const show = () => cells.forEach((c, i) => { c.textContent = input.value[i] || ""; c.classList.toggle("next", i === Math.min(input.value.length, 5)); });
  input.addEventListener("input", () => { input.value = input.value.replace(/\D/g, "").slice(0, 6); go.disabled = input.value.length !== 6; show(); });
  input.addEventListener("keydown", (e) => { if (e.key === "Enter" && !go.disabled) go.click(); });
  go.disabled = true;
  show();
  page.append(
    title("phone", "Check an iPhone", "ReThink checks your child's iPhone for bullying, worrying messages and pictures from this computer, over Wi-Fi."),
    h("label", { class: "otp" }, input, cells),
    h("p", { class: "hint" }, "Choose iPhone when you add your child in ReThink's window and this links by itself. Or link a phone for your child in ReThink on your phone, and type its code here."),
    h("div", { class: "actions" }, go, err),
  );
  setTimeout(() => input.focus(), 50);
}

// ---- 2. the parent approves --------------------------------------------------------------------------------------

function approve() {
  const status = h("div", { class: "sub" }, "Waiting…");
  const err = h("div", { class: "error", role: "alert" });
  page.append(
    title("link", "Approve This Computer", `Started from ReThink's window on this computer, it's approved by itself. Otherwise, approve “${state.computerName}” in ReThink on your phone or the website. This page moves on by itself.`),
    h("div", { class: "list" }, h("div", { class: "row" }, h("div", { class: "spinner" }), h("div", { class: "grow" }, h("div", {}, `Linking to ${state.childName || "your child"}`), status))),
    err,
    h("div", { class: "actions" }, h("button", { class: "btn secondary", onclick: async () => { await invoke("cancel_claim"); await refresh(); } }, "Use a Different Code")),
  );
  const poll = async () => {
    try {
      const s = await invoke("claim_status");
      if (s === "approved" || s.startsWith("ended")) {
        if (s.startsWith("ended")) alert(s === "ended:declined" ? "The link was declined in ReThink." : "That code has expired. Ask for a new one in ReThink.");
        return refresh();
      }
      err.textContent = "";
    } catch (e) { err.textContent = e.message; }
    timer = setTimeout(poll, 3000);
  };
  timer = setTimeout(poll, 1500);
}

// ---- 3. the iPhone, by cable, the first time ---------------------------------------------------------------------

const SERVICE_HELP = {
  windows: "To reach an iPhone by cable, Windows needs Apple Devices: install it from the Microsoft Store, then try again.",
  linux: "To reach an iPhone by cable, Linux needs usbmuxd (on Ubuntu: sudo apt install usbmuxd), then try again.",
  macos: "Your Mac couldn't reach the iPhone. Check the cable, then try again.",
};

function connect() {
  const who = state.childName || "your child";
  const steps = [
    ["1", `Connect ${who}'s iPhone to this computer with a cable.`],
    ["2", "Unlock the iPhone."],
    ["3", "When it asks, tap Trust and enter the iPhone's passcode."],
  ];
  const waiting = h("div", { class: "note" });
  const [go, err] = action("Find the iPhone", async (err) => {
    try {
      await invoke("pair");
      await refresh();
    } catch (e) {
      err.textContent = e.code === "no-service" ? SERVICE_HELP[state.os] || e.message : e.message;
    }
    waiting.textContent = "";
  });
  listen("pair-waiting", (ev) => {
    waiting.textContent = ev.payload === "unlock" ? "Unlock the iPhone to go on…" : "On the iPhone, tap Trust, then enter its passcode…";
  });
  page.append(
    title("phone", `Connect ${who}'s iPhone`, "Only the first time: after this, ReThink checks it over Wi-Fi."),
    h("div", { class: "section" }, h("div", { class: "list" }, steps.map(([n, t]) => h("div", { class: "row" }, h("div", { class: "step" }, n), h("div", { class: "grow" }, t))))),
    h("div", { class: "actions" }, go, err, waiting),
  );
}

// ---- 4. encrypted backups ----------------------------------------------------------------------------------------

function backups() {
  const pw = h("input", { class: "field", type: "password", placeholder: "Backup password", autocomplete: "off", "aria-label": "The iPhone's backup password" });
  const ask = h("div", { class: "section", hidden: true },
    h("div", { class: "header" }, "Backup Password"),
    h("div", { class: "list" }, h("div", { class: "row" }, icon("lock"), h("div", { class: "grow" }, pw))),
    h("div", { class: "footer" }, "This iPhone's backups already have a password, set on a computer before. Type it so ReThink can read them. It stays on this computer."));
  const [go, err] = action("Turn On Encrypted Backups", async (err) => {
    try {
      await invoke("prepare_backups", { password: ask.hidden ? null : pw.value });
      await refresh();
    } catch (e) {
      if (e.code === "backup-password") { ask.hidden = false; go.textContent = "Continue"; pw.focus(); return; }
      err.textContent = e.message;
    }
  });
  page.append(
    title("lock", "Encrypted Backups", `ReThink reads ${state.iphone?.name || "the iPhone"}'s messages from a backup on this computer. The backup is encrypted, with a password only this computer has. The iPhone asks for its passcode to allow it.`),
    ask, h("div", { class: "actions" }, go, err),
  );
}

// ---- 5. checking -------------------------------------------------------------------------------------------------

function home() {
  const who = state.childName || "your child";
  const live = state.live;
  const progress = h("div", { class: "bar" }, h("div", { style: `width:${live.progress || 0}%` }));
  const stage = h("div", { class: "sub" }, STAGES[live.stage] || "");
  const checking = h("div", { class: "row", hidden: !live.checking }, h("div", { class: "spinner" }), h("div", { class: "grow" }, h("div", {}, "Checking now"), stage, progress));
  const [check, err] = action("Check Now", async (err) => {
    try {
      const r = await invoke("check_now");
      err.textContent = "";
      result.textContent = r.alerts ? `Done: ${r.alerts} alert${r.alerts === 1 ? "" : "s"} sent to ReThink.` : `Done: ${r.messages} new message${r.messages === 1 ? "" : "s"} checked, nothing worrying.`;
    } catch (e) {
      if (e.code === "unlinked" || e.code === "not-trusted") return refresh();
      err.textContent = e.message;
    }
    await refresh();
  });
  const result = h("div", { class: "note" });
  const auto = h("input", { type: "checkbox", checked: state.autostart, "aria-label": "Open at login", onchange: async () => {
    auto.checked = await invoke("set_autostart", { on: auto.checked });
  } });
  const unlinkRow = h("div", { class: "row button destructive", role: "button", tabindex: "0", onclick: async () => {
    if (!confirm(`Unlink this computer? It stops checking ${who}'s iPhone, and its backup here is deleted.`)) return;
    try { await invoke("unlink"); } catch (e) { alert(e.message); }
    await refresh();
  } }, "Unlink This Computer");
  const last = state.lastError && !live.checking
    ? h("div", { class: "sub" }, state.lastError)
    : h("div", { class: "sub" }, `Next check ${when(state.nextCheck)}`);
  page.append(
    title("phone", `${who}'s iPhone`, [
      state.iphone?.name && state.iphone.name !== `${who}'s iPhone` ? `“${state.iphone.name}”` : null,
      state.iphone?.ios ? `iOS ${state.iphone.ios}` : null,
    ].filter(Boolean).join(" · ")),
    h("div", { class: "section" }, h("div", { class: "list" },
      checking,
      h("div", { class: "row", hidden: live.checking }, icon(state.lastError ? "wifi" : "check"), h("div", { class: "grow" }, h("div", {}, `Checked ${ago(state.lastCheck)}`), last)),
      h("div", { class: "row" }, icon("clock"), h("div", { class: "grow" }, h("div", {}, "Every 4 hours"), h("div", { class: "sub" }, "When the iPhone is on the same Wi-Fi as this computer"))),
      h("div", { class: "row" }, icon("image"), h("div", { class: "grow" }, h("div", {}, "Messages and pictures"), h("div", { class: "sub" }, `Messages and WhatsApp${state.photos ? ", and pictures in them, when Photo Checks are on" : ""}`))),
    ), h("div", { class: "footer" }, "Everything is read on this computer. Only alerts are sent to ReThink.")),
    check, err, result,
    h("div", { class: "section", style: "margin-top:24px" }, h("div", { class: "list" },
      h("label", { class: "row" }, icon("power"), h("div", { class: "grow" }, h("div", {}, "Open at Login"), h("div", { class: "sub" }, "Keeps checking after a restart")), h("span", { class: "switch" }, auto, h("span", {}))),
    )),
    h("div", { class: "section" }, h("div", { class: "list" }, unlinkRow)),
  );
  check.disabled = live.checking;
  timer = setTimeout(refresh, 60_000);
}

listen("live", (ev) => {
  if (!state || state.screen !== "home") return;
  const wasChecking = state.live.checking;
  state.live = ev.payload;
  if (wasChecking !== ev.payload.checking) return refresh();
  const bar = page.querySelector(".bar");
  const sub = page.querySelector(".row:not([hidden]) .sub");
  if (bar) { bar.firstChild.style.width = `${ev.payload.progress || 0}%`; bar.classList.toggle("unknown", ev.payload.stage === "finding"); }
  if (sub) sub.textContent = STAGES[ev.payload.stage] || "";
});
listen("changed", () => refresh());

/** The parent chose, in the dashboard, to check their child's iPhone from this computer: link with that code. */
async function takeLink() {
  const code = await invoke("take_pending_link");
  if (!code) return;
  if (state && ["connect", "backups", "home"].includes(state.screen)) {
    return alert(`This computer already checks ${state.childName || "a child"}'s iPhone. To check another, unlink it here first.`);
  }
  if (state?.screen === "approve") await invoke("cancel_claim").catch(() => {});
  try { await invoke("claim", { code }); } catch (e) { alert(e?.message || String(e)); }
  await refresh();
}
listen("pending-link", () => takeLink());

// ---- a stand-in for looking at the pages outside the app ----------------------------------------------------------

async function fake(cmd) {
  const screen = new URLSearchParams(location.search).get("screen") || "link";
  await new Promise((r) => setTimeout(r, 300));
  if (cmd === "status") return {
    screen, childName: "Alex", computerName: "Family Laptop", os: "windows", photos: true, autostart: true,
    iphone: { name: "Alex's iPhone", ios: "18.2" }, lastCheck: Date.now() / 1000 - 2 * 3600, nextCheck: Date.now() / 1000 + 2 * 3600,
    lastError: new URLSearchParams(location.search).get("error"), live: { checking: new URLSearchParams(location.search).has("checking"), stage: "backing-up", progress: 42 },
  };
  if (cmd === "claim_status") return "waiting";
  if (cmd === "pair") throw { code: "no-service", message: "Apple's iPhone service isn't running on this computer." };
  if (cmd === "prepare_backups") throw { code: "backup-password", message: "The iPhone's backups already have a password." };
  return null;
}

// The window's own title bar on Windows and Linux (the app takes the system's away there; a Mac keeps its own):
// ReThink's look, with Minimise and Close, and dragged to move the window.
function windowFrame() {
  if (!T?.window || /Mac/.test(navigator.userAgent)) return;
  const w = T.window.getCurrentWindow();
  const glyph = (d) => `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round">${d}</svg>`;
  const button = (d, label, onclick, cls) => h("button", { type: "button", class: "frame-button" + (cls ? " " + cls : ""), "aria-label": label, title: label, tabindex: "-1", html: glyph(d), onclick });
  const bar = h("div", { class: "frame" }, h("div", { class: "frame-buttons" },
    button('<path d="M5 12h14"/>', "Minimise", () => w.minimize()),
    button('<path d="M18 6 6 18"/><path d="m6 6 12 12"/>', "Close", () => w.close(), "close")));
  bar.addEventListener("mousedown", (e) => { if (e.button === 0 && e.target === bar) w.startDragging().catch(() => {}); });
  document.documentElement.classList.add("framed");
  document.body.prepend(bar);
}
windowFrame();

refresh().then(takeLink).catch((e) => { page.textContent = e?.message || String(e); });
