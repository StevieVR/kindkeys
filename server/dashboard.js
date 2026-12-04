"use strict";
// KindKeys parent dashboard. All user-supplied text is inserted with textContent (never innerHTML).

const KEY_STORE = "kk_parent_key";
const SEEN_STORE = "kk_last_seen_alert";
const $ = (id) => document.getElementById(id);
let parentKey = localStorage.getItem(KEY_STORE);
let refreshTimer = null;
let codeTimer = null;
let codeExpiresAt = 0;
let lastSeen = Number(localStorage.getItem(SEEN_STORE) || 0);
let firstLoad = true;

async function api(method, path, body) {
  const headers = { "Content-Type": "application/json" };
  if (parentKey) headers.Authorization = "Bearer " + parentKey;
  const res = await fetch(path, { method, headers, body: body ? JSON.stringify(body) : undefined });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const err = new Error(data.error || res.statusText);
    err.status = res.status;
    throw err;
  }
  return data;
}

function el(tag, attrs = {}, ...children) {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") n.className = v;
    else if (k.startsWith("on")) n.addEventListener(k.slice(2), v);
    else n.setAttribute(k, v);
  }
  for (const c of children) if (c != null) n.append(c instanceof Node ? c : String(c));
  return n;
}

function show(view) {
  for (const v of ["viewWelcome", "viewKey", "viewMain"]) $(v).classList.toggle("hidden", v !== view);
  const actions = $("headerActions");
  actions.replaceChildren();
  if (view === "viewMain") actions.append(el("button", { onclick: refresh }, "Refresh"));
}

function when(iso) {
  if (!iso) return "unknown time";
  const d = new Date(iso);
  if (isNaN(d)) return iso;
  const mins = Math.round((Date.now() - d.getTime()) / 60000);
  const rel = mins < 1 ? "just now" : mins < 60 ? `${mins} min ago` : mins < 1440 ? `${Math.round(mins / 60)} h ago`
    : `${Math.round(mins / 1440)} days ago`;
  return `${rel} · ${d.toLocaleString()}`;
}

const LEVEL_LABEL = { alert: "Hurtful", warn: "Possibly hurtful", wellbeing: "Wellbeing", info: "Info" };

function renderAlerts(alerts) {
  const box = $("alerts");
  box.replaceChildren();
  if (!alerts.length) {
    box.append(el("div", { class: "card empty" },
      el("div", { style: "font-size:32px" }, "🌤"),
      el("p", {}, "No alerts. Nothing flagged has been sent."),
      el("p", { class: "muted" }, "Alerts appear here when your child sends a message that KindKeys flagged as hurtful, or one that suggests they may be struggling.")));
    return;
  }
  for (const a of alerts) {
    const why = a.reason ? `Matched “${a.reason}”` : a.score != null ? `AI confidence ${Math.round(a.score * 100)}%` : "";
    const card = el("article", { class: "alert" + (!firstLoad && a.id > lastSeen ? " new" : "") },
      el("div", { class: "row", style: "justify-content:space-between" },
        el("span", { class: "badge " + a.level }, LEVEL_LABEL[a.level] || a.level),
        el("span", { class: "muted" }, when(a.occurred_at || a.received_at))),
      el("dl", { class: "meta" },
        el("dt", {}, "Phone"), el("dd", {}, a.device_name),
        el("dt", {}, "App"), el("dd", {}, a.app_name || a.app_package || (a.platform === "ios" ? "Not shared by iPhone" : "Unknown")),
        el("dt", {}, "Sent to"), el("dd", {}, a.recipient || (a.platform === "ios" ? "Not shared by iPhone" : "Unknown")),
        why ? el("dt", {}, "Why") : null, why ? el("dd", {}, why) : null),
      el("blockquote", {}, a.message),
      a.level === "wellbeing"
        ? el("p", { class: "muted" }, "This message suggests your child may be going through something hard. A calm, caring check-in usually helps more than a confrontation. In the US you can call or text 988 for guidance any time.")
        : null,
      el("div", { class: "row", style: "justify-content:flex-end" },
        el("button", { class: "link", onclick: () => removeAlert(a.id) }, "Delete")));
    box.append(card);
  }
}

function renderDevices(devices) {
  const box = $("devices");
  box.replaceChildren();
  if (!devices.length) {
    box.append(el("p", { class: "muted" }, "No phones linked yet. Use the code above on your child's phone."));
    return;
  }
  for (const d of devices) {
    const s = d.status || {};
    const chips = el("div", { class: "chips" });
    const chip = (ok, yes, no) => chips.append(el("span", { class: "chip " + (ok ? "ok" : "bad") }, ok ? yes : no));
    if (d.status && d.platform === "ios") {
      if (s.keyboard_used_at) chips.append(el("span", { class: "chip ok" }, "Keyboard last used " + when(s.keyboard_used_at)));
      else chip(false, "", "Keyboard not set up yet (needs Allow Full Access)");
    } else if (d.status) {
      chip(s.guard_enabled, "Protection on", "Protection is OFF");
      chip(s.notifications_allowed, "Status notification shown", "Notification blocked");
    } else {
      chips.append(el("span", { class: "chip" }, "Waiting for first check-in"));
    }
    box.append(el("div", { class: "device" },
      el("div", { class: "row", style: "justify-content:space-between" },
        el("b", {}, d.name),
        el("button", { class: "link danger", onclick: () => unlink(d) }, "Unlink")),
      el("div", { class: "muted" }, `${d.platform === "ios" ? "iPhone" : "Android"} · last seen ${when(d.last_seen)}`),
      chips));
  }
}

function tickCode() {
  const left = Math.max(0, Math.round((codeExpiresAt - Date.now()) / 1000));
  if (!left) {
    $("pairCode").textContent = "––––––";
    $("pairExpiry").textContent = "Code expired. Make a new one to link another phone.";
    return;
  }
  $("pairExpiry").textContent = `Expires in ${Math.floor(left / 60)}:${String(left % 60).padStart(2, "0")}`;
}

function setCode(code, expiresIn) {
  $("pairCode").textContent = code || "––––––";
  codeExpiresAt = code ? Date.now() + expiresIn * 1000 : 0;
  clearInterval(codeTimer);
  codeTimer = setInterval(tickCode, 1000);
  tickCode();
}

async function refresh() {
  try {
    const [fam, list] = await Promise.all([api("GET", "/api/family"), api("GET", "/api/alerts?limit=200")]);
    if (!codeExpiresAt || Date.now() > codeExpiresAt) setCode(fam.pairing_code, fam.pairing_expires_in);
    renderDevices(fam.devices);
    renderAlerts(list.alerts);
    const newest = list.alerts.length ? list.alerts[0].id : 0;
    if (!firstLoad && newest > lastSeen) notify(list.alerts.filter((a) => a.id > lastSeen));
    if (newest > lastSeen) {
      lastSeen = newest;
      localStorage.setItem(SEEN_STORE, String(lastSeen));
    }
    firstLoad = false;
    $("lastRefresh").textContent = "Updated " + new Date().toLocaleTimeString();
  } catch (e) {
    if (e.status === 401) return signOut();
    $("lastRefresh").textContent = "Can't reach the server. Retrying…";
  }
}

function notify(newAlerts) {
  if (!("Notification" in window) || Notification.permission !== "granted") return;
  for (const a of newAlerts.slice(0, 3)) {
    const where = [a.app_name, a.recipient && "to " + a.recipient].filter(Boolean).join(" ");
    new Notification(a.level === "wellbeing" ? "KindKeys: wellbeing check" : "KindKeys: hurtful message sent", {
      body: `${a.device_name}${where ? " · " + where : ""}\n“${a.message.slice(0, 120)}”`,
    });
  }
}

async function removeAlert(id) {
  if (!confirm("Delete this alert? This can't be undone.")) return;
  await api("DELETE", `/api/alerts/${id}`);
  refresh();
}

async function unlink(d) {
  if (!confirm(`Unlink ${d.name}? It will stop sending alerts until it's linked again.`)) return;
  await api("DELETE", `/api/devices/${d.id}`);
  refresh();
}

function startMain() {
  show("viewMain");
  $("serverAddr").textContent = location.origin;
  firstLoad = true;
  refresh();
  clearInterval(refreshTimer);
  refreshTimer = setInterval(refresh, 15000);
}

function signOut() {
  localStorage.removeItem(KEY_STORE);
  parentKey = null;
  clearInterval(refreshTimer);
  show("viewWelcome");
}

$("btnCreate").addEventListener("click", async () => {
  try {
    const r = await api("POST", "/api/families");
    parentKey = r.parent_key;
    localStorage.setItem(KEY_STORE, parentKey);
    lastSeen = 0;
    localStorage.setItem(SEEN_STORE, "0");
    $("newKey").textContent = r.parent_key;
    show("viewKey");
  } catch (e) {
    $("welcomeError").textContent = e.message;
  }
});
$("btnCopyKey").addEventListener("click", async () => {
  try { await navigator.clipboard.writeText($("newKey").textContent); $("btnCopyKey").textContent = "Copied ✓"; }
  catch { $("btnCopyKey").textContent = "Select and copy the key above"; }
});
$("btnKeySaved").addEventListener("click", startMain);
$("btnSignIn").addEventListener("click", async () => {
  parentKey = $("inpKey").value.trim();
  try {
    await api("GET", "/api/family");
    localStorage.setItem(KEY_STORE, parentKey);
    startMain();
  } catch (e) {
    parentKey = null;
    $("welcomeError").textContent = e.status === 401 ? "That key isn't recognised." : e.message;
  }
});
$("btnNewCode").addEventListener("click", async () => {
  const r = await api("POST", "/api/family/pairing-code");
  setCode(r.pairing_code, r.pairing_expires_in);
});
$("btnNotify").addEventListener("click", async () => {
  if (!("Notification" in window)) return alert("This browser doesn't support notifications.");
  const p = await Notification.requestPermission();
  $("btnNotify").textContent = p === "granted" ? "Browser notifications on ✓" : "Notifications blocked in browser settings";
});
$("btnSignOut").addEventListener("click", signOut);
$("btnDeleteFamily").addEventListener("click", async () => {
  if (!confirm("Delete your family, unlink every phone and erase all alerts? This can't be undone.")) return;
  await api("DELETE", "/api/family");
  signOut();
});

if (parentKey) startMain(); else show("viewWelcome");
