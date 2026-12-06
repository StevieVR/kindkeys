// ReThink's parent website: the same things as the parent's iPhone app, from any browser.
// Everything shown comes from the server API (/v1/...). Text from the server is only ever set as text.
"use strict";

const $app = document.getElementById("app");
const state = { token: localStorage.getItem("rethink.token"), tab: "family", family: null, alerts: [], requests: [], view: null };

// ---- small helpers -----------------------------------------------------------------------------

function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (k === "class") el.className = v;
    else if (k === "style") el.style.cssText = v;
    else if (k in el && typeof v !== "string") el[k] = v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const kid of kids.flat()) if (kid !== null && kid !== undefined && kid !== false) el.append(kid instanceof Node ? kid : String(kid));
  return el;
}

function show(...kids) {
  $app.replaceChildren(...kids.flat().filter((k) => k !== null && k !== undefined && k !== false));
}

async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: { "Content-Type": "application/json", ...(state.token ? { Authorization: "Bearer " + state.token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401 && state.token && !path.startsWith("/v1/auth")) { signOut(); throw new Error("Please sign in again."); }
  if (!res.ok) throw new Error(data.error || `Something went wrong (${res.status}).`);
  return data;
}

const COLORS = { blue: "#007aff", purple: "#af52de", pink: "#ff2d55", red: "#ff3b30", orange: "#ff9500", yellow: "#ffcc00", green: "#34c759", teal: "#30b0c7", indigo: "#5856d6" };
const minutes = (m) => (m < 60 ? `${m} min` : m % 60 ? `${Math.floor(m / 60)} hr ${m % 60} min` : `${m / 60} hr`);
const ago = (ms) => {
  const s = (Date.now() - ms) / 1000;
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} hr ago`;
  return new Date(ms).toLocaleDateString();
};
const count = (n, one, many = one + "s") => `${n} ${n === 1 ? one : many}`;
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

function avatar(name, color, size = 40) {
  return h("div", { class: "avatar", style: `width:${size}px;height:${size}px;font-size:${size * 0.45}px;background:linear-gradient(${COLORS[color] || COLORS.blue}bb,${COLORS[color] || COLORS.blue})` },
    (name || "?").slice(0, 1).toUpperCase());
}
const icon = (glyph, color) => h("div", { class: "icon-box", style: `background:${color}` }, glyph);
const section = (header, rows, footer) => h("div", { class: "section" }, header ? h("div", { class: "header" }, header) : null,
  h("div", { class: "list" }, rows), footer ? h("div", { class: "footer" }, footer) : null);
const row = (...kids) => h("div", { class: "row" + (kids[0]?.classList?.contains("icon-box") ? " icon" : "") }, kids);
const linkRow = (onclick, ...kids) => h("div", { class: "row link" + (kids[0]?.classList?.contains("icon-box") ? " icon" : ""), onclick, tabindex: 0, role: "button" }, kids);
const buttonRow = (label, onclick, destructive) => h("div", { class: "row button" + (destructive ? " destructive" : ""), onclick, tabindex: 0, role: "button" }, label);
const toggle = (checked, onchange) => h("input", { type: "checkbox", class: "switch", checked, onchange: (e) => onchange(e.target.checked) });
const errorBox = () => h("div", { class: "error", hidden: true });
function showError(box, e) { box.textContent = e.message || String(e); box.hidden = false; }

function nav(title, back, action) {
  return h("div", { class: "nav" }, back ? h("button", { class: "back", onclick: back }, "Back") : null,
    h("div", { class: "spacer" }), action || null);
}

// ---- signing in --------------------------------------------------------------------------------

function signOut() {
  if (state.token) fetch("/v1/auth/signout", { method: "POST", headers: { Authorization: "Bearer " + state.token } }).catch(() => {});
  localStorage.removeItem("rethink.token");
  Object.assign(state, { token: null, family: null, alerts: [], requests: [], view: null, tab: "family" });
  render();
}

function signedIn(token) {
  state.token = token;
  localStorage.setItem("rethink.token", token);
  refresh();
}

function authPage(mode = "signin") {
  const err = errorBox();
  const name = h("input", { type: "text", placeholder: "Name", autocomplete: "name" });
  const email = h("input", { type: "email", placeholder: "Email", autocomplete: "username" });
  const password = h("input", { type: "password", placeholder: mode === "signup" ? "Password (8 or more characters)" : "Password", autocomplete: mode === "signup" ? "new-password" : "current-password" });
  const key = h("input", { type: "text", placeholder: "Recovery key", autocomplete: "off" });
  const submit = h("button", { class: "btn", type: "submit" }, mode === "signup" ? "Create Account" : mode === "recover" ? "Reset Password" : "Sign In");
  const form = h("form", {
    onsubmit: async (e) => {
      e.preventDefault();
      submit.disabled = true;
      try {
        if (mode === "signup") {
          const r = await api("POST", "/v1/auth/signup", { name: name.value, email: email.value, password: password.value, deviceName: "Web browser" });
          recoveryPage(r.recoveryKey, r.token);
        } else if (mode === "recover") {
          const r = await api("POST", "/v1/auth/recover", { email: email.value, recoveryKey: key.value, newPassword: password.value });
          recoveryPage(r.recoveryKey, r.token);
        } else {
          const r = await api("POST", "/v1/auth/signin", { email: email.value, password: password.value, deviceName: "Web browser" });
          signedIn(r.token);
        }
      } catch (e2) { showError(err, e2); submit.disabled = false; }
    },
  },
  section(null, [mode === "signup" ? row(name) : null, row(email), mode === "recover" ? row(key) : null, row(password)].filter(Boolean)),
  err, submit);
  show(h("div", { class: "center-page" },
    h("div", { class: "logo", "aria-hidden": "true" }, "✎"),
    h("h1", { class: "large", style: "text-align:center" }, mode === "signup" ? "Create Account" : mode === "recover" ? "Reset Password" : "ReThink"),
    h("p", { class: "subtitle", style: "text-align:center;margin-top:-6px" },
      mode === "recover" ? "Use the recovery key you saved when you created your account." : "Kinder messages, and a family that's looking out for each other."),
    form,
    h("div", { style: "text-align:center;margin-top:20px;display:grid;gap:10px" },
      mode !== "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("signin"); } }, "Sign in instead") : null,
      mode !== "signup" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("signup"); } }, "Create an account") : null,
      mode === "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("recover"); } }, "Forgot password?") : null)));
  (mode === "signup" ? name : email).focus();
}

function recoveryPage(key, token) {
  const saved = toggle(false, (on) => { cont.disabled = !on; });
  const cont = h("button", { class: "btn", disabled: true, onclick: () => signedIn(token) }, "Continue");
  show(h("div", { class: "center-page" },
    h("h1", { class: "large", style: "text-align:center" }, "Your Recovery Key"),
    h("p", { class: "subtitle", style: "text-align:center;margin-top:-6px" },
      "If you forget your password, this key is the only way back into your account. Keep it somewhere safe, like your password manager."),
    section(null, [h("div", { class: "key" }, key)]),
    section(null, [row(h("div", { class: "grow" }, "I've saved my recovery key"), saved)]),
    cont));
}

// ---- data ----------------------------------------------------------------------------------------

async function refresh() {
  if (!state.token) return render();
  try {
    const [family, alerts, requests] = await Promise.all([api("GET", "/v1/family"), api("GET", "/v1/alerts?limit=200"), api("GET", "/v1/requests")]);
    Object.assign(state, { family, alerts: alerts.alerts, requests: requests.requests });
  } catch (e) { state.loadError = e.message; }
  if (!state.view) render();
}
setInterval(() => { if (state.token && !state.view && document.visibilityState === "visible") refresh(); }, 20000);

// ---- pages ---------------------------------------------------------------------------------------

function render() {
  if (!state.token) return authPage();
  if (state.view) return state.view();
  const page = state.tab === "alerts" ? alertsPage(null) : state.tab === "settings" ? settingsPage() : familyPage();
  show(page, tabBar());
}

function tabBar() {
  const tab = (id, glyph, label) => h("button", { class: state.tab === id ? "on" : "", onclick: () => { state.tab = id; render(); } },
    h("span", { class: "glyph", "aria-hidden": "true" }, glyph), label);
  return h("nav", { class: "tabs" }, tab("family", "◉", "Family"), tab("alerts", "◔", "Alerts"), tab("settings", "⚙", "Settings"));
}

function open(view) { state.view = view; view(); window.scrollTo(0, 0); }
function close() { state.view = null; refresh(); render(); }

function requestText(r) {
  if (r.kind === "time") return `For ${minutes(r.detail.minutes || 15)} more${r.detail.name ? " on " + r.detail.name : ""}`;
  if (r.kind === "app") return `To use ${r.detail.name || r.detail.package || "a new app"}`;
  return `To visit ${r.detail.host || "a website"}`;
}

function requestRows(list) {
  return list.map((r) => row(h("div", { class: "grow" },
    h("div", { style: "font-weight:600" }, `${r.childName || "Your child"} is asking`),
    h("div", { class: "sub" }, requestText(r) + (r.note ? ` · “${r.note}”` : ""))),
  h("div", { class: "buttons" },
    h("button", { class: "btn small secondary", onclick: () => decide(r, false) }, "Don't Allow"),
    h("button", { class: "btn small", onclick: () => decide(r, true) }, "Allow"))));
}

async function decide(r, approve) {
  await api("POST", `/v1/requests/${r.id}`, { decision: approve ? "approve" : "deny" });
  await refresh();
  if (state.view) state.view();
}

function familyPage() {
  const f = state.family;
  const kids = f?.children || [];
  return h("div", { class: "top" },
    h("h1", { class: "large" }, f?.family?.name || "Family"),
    state.loadError && !f ? h("div", { class: "error" }, state.loadError) : null,
    state.requests.length ? section("Requests", requestRows(state.requests)) : null,
    kids.length ? section(null, kids.map((c) => linkRow(() => open(() => childPage(c.id)),
      avatar(c.name, c.color, 48),
      h("div", { class: "grow" }, h("div", { style: "font-weight:600" }, c.name), h("div", { class: "sub" }, childSummary(c))),
      c.pendingRequests ? h("span", { class: "badge" }, c.pendingRequests) : null)))
      : f ? section(null, [h("div", { class: "row center", style: "flex-direction:column;padding:24px" },
        h("div", { style: "font-weight:600" }, "Add Your First Child"),
        h("div", { class: "notice" }, "Then link their phone, choose their limits and get alerts."))]) : null,
    section(null, [buttonRow("Add Child", addChildDialog)]));
}

function childSummary(c) {
  const n = (c.devices || []).length;
  const parts = [n === 0 ? "No phone linked" : n === 1 ? "1 phone" : `${n} phones`];
  if (c.todayMinutes) parts.push(`${minutes(c.todayMinutes)} today`);
  if (c.alertsToday) parts.push(c.alertsToday === 1 ? "1 alert" : `${c.alertsToday} alerts`);
  return parts.join(" · ");
}

function addChildDialog() {
  const err = errorBox();
  const name = h("input", { type: "text", placeholder: "First name" });
  const year = h("select", {}, Array.from({ length: 16 }, (_, i) => new Date().getFullYear() - 3 - i).map((y) => h("option", { value: y, selected: y === new Date().getFullYear() - 10 }, y)));
  const dlg = h("dialog", {}, h("form", {
    class: "inner", method: "dialog",
    onsubmit: async (e) => {
      e.preventDefault();
      try {
        const r = await api("POST", "/v1/children", { name: name.value, birthYear: Number(year.value) });
        dlg.close(); dlg.remove();
        await refresh();
        open(() => linkPage(r.child));
      } catch (e2) { showError(err, e2); }
    },
  }, h("h1", { class: "large", style: "font-size:28px" }, "Add Child"),
  section(null, [row(name), row(h("div", { class: "grow" }, "Year of birth"), year)]), err,
  h("div", { class: "buttons" }, h("button", { class: "btn secondary", type: "button", onclick: () => { dlg.close(); dlg.remove(); } }, "Cancel"),
    h("button", { class: "btn", type: "submit" }, "Add"))));
  document.body.append(dlg);
  dlg.showModal();
  name.focus();
}

// Linking a phone: a code for the child's phone, then approving it.
async function linkPage(child) {
  let offer, link, approved = false, timer, shown = "", countdown = null;
  const back = () => { clearInterval(timer); close(); };
  const left = () => (offer ? Math.max(0, Math.round((offer.expiresAt - Date.now()) / 1000)) : 0);
  const clock = () => `Code works for ${Math.floor(left() / 60)}:${String(left() % 60).padStart(2, "0")}`;
  // Only rebuilt when what's shown changes, so a click never lands on a button that's being replaced.
  const draw = () => {
    if (state.view !== current) return clearInterval(timer);
    if (link?.status === "approved") approved = true;
    const page = approved ? "approved" : link?.status === "claimed" && link.device ? "claimed" + link.id : offer ? `code${offer.id}${left() > 0}` : "none";
    if (page === shown) { if (countdown) countdown.textContent = clock(); return; }
    shown = page;
    countdown = offer && left() > 0 && page.startsWith("code") ? h("p", { class: "notice" }, clock()) : null;
    show(nav("", back), approved
      ? h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, "Phone Linked"),
        h("p", { class: "subtitle" }, `${link?.device?.name || "The phone"} now belongs to ${child.name}. Next, ${child.name} turns on ReThink Keyboard: the app shows them how.`),
        h("button", { class: "btn", onclick: back }, "Done"))
      : page.startsWith("claimed")
        ? h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, "Approve This Phone?"),
          h("p", { class: "subtitle" }, `“${link.device.name}” wants to link to ${child.name}${link.device.model ? ` (${link.device.model})` : ""}. Only approve it if it's ${child.name}'s phone and it's in front of you.`),
          h("div", { class: "buttons" }, h("button", { class: "btn secondary", onclick: () => decideLink(false) }, "Don't Allow"),
            h("button", { class: "btn", onclick: () => decideLink(true) }, "Approve")))
        : h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, `Link ${child.name}'s Phone`),
          h("p", { class: "subtitle" }, `On ${child.name}'s phone, open ReThink, choose to set up a child's phone, tap Enter Code and type:`),
          offer ? h("div", { class: "code" }, offer.code.slice(0, 3) + " " + offer.code.slice(3)) : h("p", {}, "…"),
          countdown || (offer ? h("button", { class: "btn small", onclick: start }, "Make a New Code") : null),
          h("p", { class: "notice", style: "margin-top:24px" }, "The ReThink app on a parent's iPhone also shows a QR code to scan.")));
  };
  const poll = async () => {
    if (state.view !== current) return clearInterval(timer);
    if (offer && !approved) {
      try { link = (await api("GET", `/v1/links/${offer.id}`)).link; } catch { /* keep trying */ }
    }
    draw();
  };
  const start = async () => {
    try { offer = await api("POST", `/v1/children/${child.id}/links`); link = null; draw(); }
    catch (e) { show(nav("", back), h("div", { class: "error" }, e.message)); }
  };
  const decideLink = async (ok) => {
    try {
      await api("POST", `/v1/links/${link.id}/${ok ? "approve" : "deny"}`);
      if (ok) { approved = true; clearInterval(timer); draw(); } else start();
    } catch (e) { alert(e.message); start(); }
  };
  const current = state.view;
  timer = setInterval(poll, 2000);
  await start();
}

// One child: like Screen Time's page for a family member.
async function childPage(id) {
  const current = state.view;
  show(nav("", close), h("p", { class: "notice" }, "Loading…"));
  let d, week, apps;
  try {
    [d, week] = await Promise.all([api("GET", `/v1/children/${id}`), api("GET", `/v1/children/${id}/usage?days=7`)]);
  } catch (e) { show(nav("", close), h("div", { class: "error" }, e.message)); return; }
  if (state.view !== current) return;
  const c = d.child;
  const p = c.policy;
  const hasIPhone = (c.devices || []).some((x) => x.platform === "ios");
  let saveTimer;
  const save = () => {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => api("PUT", `/v1/children/${id}/policy`, { policy: p }).catch((e) => alert(e.message)), 500);
  };
  const set = (fn) => (v) => { fn(v); save(); };
  const draw = () => {
    const max = Math.max(60, ...week.days.map((x) => x.minutes));
    const st = p.screenTime;
    show(nav("", close),
      h("div", { class: "hero" }, avatar(c.name, c.color, 80), h("h2", {}, c.name), c.birthYear ? h("p", {}, `Age ${new Date().getFullYear() - c.birthYear}`) : null),
      section("Screen Time", [
        h("div", { class: "row", style: "display:block" },
          h("div", { class: "notice" }, "Today"), h("div", { class: "big" }, minutes(d.today.minutes)),
          d.today.bonusMinutes ? h("div", { class: "notice" }, `Includes ${minutes(d.today.bonusMinutes)} of extra time`) : null,
          h("div", { class: "bars" }, week.days.map((x) => h("div", {},
            h("span", { class: "bar" + (x.day === d.today.day ? " today" : ""), style: `height:${(x.minutes / max) * 90}%`, title: minutes(x.minutes) }),
            h("small", {}, DAYS[new Date(x.day + "T12:00:00").getDay()].slice(0, 1)))))),
        ...(week.days.at(-1)?.apps || []).slice(0, 3).map((a) => row(h("div", { class: "grow" }, a.name), h("div", { class: "value" }, minutes(a.minutes)))),
        row(h("div", { class: "grow" }, "Give extra time today"), h("select", {
          onchange: async (e) => { if (e.target.value) { await api("POST", `/v1/children/${id}/bonus`, { minutes: Number(e.target.value) }); childPage(id); } },
        }, h("option", { value: "" }, "Choose…"), [15, 30, 60, 120].map((m) => h("option", { value: m }, minutes(m))))),
      ], hasIPhone ? `Screen time is counted on Android phones. For iPhones, see Apple's Screen Time on your own iPhone (Settings › Screen Time › ${c.name}).` : null),
      section("Phones", [
        ...(c.devices || []).map((dev) => row(
          h("div", { class: "grow" }, h("div", {}, dev.name), h("div", { class: "sub" }, [`Seen ${ago(dev.lastSeen)}`,
            dev.status?.battery != null ? `${Math.round(dev.status.battery * 100)}% battery` : null,
            ...Object.entries(dev.status?.protections || {}).filter(([, v]) => !v).map(([k]) => `⚠︎ ${k} off`)].filter(Boolean).join(" · "))),
          dev.platform === "android" ? h("button", { class: "btn small secondary", onclick: async () => { await api("POST", `/v1/devices/${dev.id}/lock`, { locked: !dev.locked }); dev.locked = !dev.locked; draw(); } }, dev.locked ? "Unlock" : "Lock") : null,
          h("button", { class: "btn small secondary", onclick: async (e) => { await api("POST", `/v1/devices/${dev.id}/commands`, { kind: "ring" }); e.target.textContent = "Sent"; } }, "Play Sound"),
          h("button", { class: "btn small danger", onclick: async () => { if (confirm(`Unlink ${dev.name}?`)) { await api("DELETE", `/v1/devices/${dev.id}`); childPage(id); } } }, "Unlink"))),
        buttonRow("Add Phone", () => open(() => linkPage(c))),
      ]),
      d.requests.length ? section("Requests", requestRows(d.requests.map((r) => ({ ...r, childName: c.name })))) : null,
      section("Daily Limits", [
        row(icon("⧖", "#5856d6"), h("div", { class: "grow" }, "Daily limits"), toggle(st.enabled, set((v) => { st.enabled = v; draw(); }))),
        ...(st.enabled ? DAYS.map((day, i) => row(h("div", { class: "grow" }, day), h("select", { onchange: (e) => { st.dailyMinutes[i] = e.target.value === "" ? null : Number(e.target.value); save(); } },
          h("option", { value: "", selected: st.dailyMinutes[i] == null }, "No limit"),
          Array.from({ length: 40 }, (_, k) => (k + 1) * 15).map((m) => h("option", { value: m, selected: st.dailyMinutes[i] === m }, minutes(m)))))) : []),
      ], "How long the phones can be used each day. Always-allowed apps don't count."),
      scheduleSection("Downtime", "☾", "#5856d6", st.downtime, save, draw, "At bedtime, only always-allowed apps and calls work."),
      scheduleSection("School Time", "✎", "#ff9500", st.schoolTime, save, draw, "During lessons, only always-allowed apps work."),
      section("Apps", [
        row(icon("✓", "#34c759"), h("div", { class: "grow" }, "Approve new apps"), toggle(p.apps.approveNew, set((v) => { p.apps.approveNew = v; }))),
        linkRow(async () => { apps = apps || (await api("GET", `/v1/children/${id}/apps`)).apps; open(() => appsPage(c, p, apps, save)); },
          icon("▦", "#007aff"), h("div", { class: "grow" }, "App limits and blocking"),
          h("div", { class: "value" }, [count(Object.keys(p.apps.limits).length, "limit"), count(p.apps.blocked.length, "blocked", "blocked")].join(" · "))),
      ], hasIPhone ? "Enforced on Android phones. On iPhone, Apple only lets its own Screen Time limit apps." : null),
      section("Websites", [
        row(h("div", { class: "grow" }, "Block adult websites"), toggle(p.web.blockAdult, set((v) => { p.web.blockAdult = v; }))),
        row(h("div", { class: "grow" }, "SafeSearch"), toggle(p.web.safeSearch, set((v) => { p.web.safeSearch = v; }))),
        row(h("div", { class: "grow" }, "Only allowed websites"), toggle(p.web.allowListOnly, set((v) => { p.web.allowListOnly = v; draw(); }))),
        hostRow(p.web.allowListOnly ? "Allowed" : "Always allow", p.web.allowed, save, draw),
        p.web.allowListOnly ? null : hostRow("Never allow", p.web.blocked, save, draw),
      ].filter(Boolean)),
      section("ReThink Keyboard", [
        row(icon("!", "#ff9500"), h("div", { class: "grow" }, "Hurtful message alerts"), toggle(p.keyboard.alerts, set((v) => { p.keyboard.alerts = v; }))),
        row(icon("❝", "#30b0c7"), h("div", { class: "grow" }, "Include the message"), toggle(p.keyboard.shareText, set((v) => { p.keyboard.shareText = v; }))),
        row(icon("♥", "#ff2d55"), h("div", { class: "grow" }, "Wellbeing alerts"), toggle(p.keyboard.wellbeing, set((v) => { p.keyboard.wellbeing = v; }))),
      ], "You're told when a message ReThink warned about is sent anyway, or a message suggests your child is struggling."),
      section("Location", [
        row(icon("➤", "#007aff"), h("div", { class: "grow" }, "Share location"), toggle(p.location.enabled, set((v) => { p.location.enabled = v; draw(); }))),
        p.location.enabled ? (d.location
          ? row(h("div", { class: "grow" }, h("div", {}, `${d.location.deviceName || "Phone"} · ${ago(d.location.at)}`),
            h("div", { class: "sub" }, `${d.location.lat.toFixed(5)}, ${d.location.lon.toFixed(5)} (within ${Math.round(d.location.accuracy || 0)} m)`)),
          h("a", { href: `https://maps.apple.com/?ll=${d.location.lat},${d.location.lon}&q=${encodeURIComponent(c.name)}`, target: "_blank", rel: "noopener noreferrer" }, "Map"))
          : row(h("div", { class: "notice" }, `No location yet. ${c.name}'s phone will ask them to allow it.`))) : null,
      ].filter(Boolean), `${c.name} is asked before their phone shares its location, and can see that it's on.`),
      section(null, [linkRow(() => open(() => alertsPage(id)), h("div", { class: "grow" }, "Alerts"),
        h("div", { class: "value" }, String(state.alerts.filter((a) => a.childId === id && a.level !== "info").length)))]),
      hasIPhone ? section("Limits on iPhone", [row(h("div", { class: "notice" },
        "On your iPhone: Settings › Screen Time › ", c.name, ". Set Downtime, App Limits, Always Allowed, and in Content & Privacy Restrictions limit adult websites and choose Don't Allow for Keyboard Changes, so ReThink stays on. ",
        h("a", { href: "https://support.apple.com/108806", target: "_blank", rel: "noopener noreferrer" }, "Apple's guide")))]) : null,
      section(null, [buttonRow(`Remove ${c.name}`, async () => {
        if (confirm(`Remove ${c.name}? This unlinks their phones and deletes their alerts, screen time and locations.`)) { await api("DELETE", `/v1/children/${id}`); close(); }
      }, true)]));
  };
  draw();
}

function scheduleSection(title, glyph, color, s, save, draw, footer) {
  const time = (key) => h("input", { type: "time", value: s[key], style: "border:0;background:none;color:inherit", onchange: (e) => { s[key] = e.target.value; save(); } });
  return section(title, [
    row(icon(glyph, color), h("div", { class: "grow" }, title), toggle(s.enabled, (v) => { s.enabled = v; save(); draw(); })),
    ...(s.enabled ? [
      row(h("div", { class: "grow" }, "From"), time("start")),
      row(h("div", { class: "grow" }, "To"), time("end")),
      row(h("div", { class: "days" }, DAYS.map((d, i) => h("button", {
        class: s.days.includes(i) ? "on" : "", title: d, "aria-pressed": String(s.days.includes(i)),
        onclick: () => { s.days = s.days.includes(i) ? s.days.filter((x) => x !== i) : [...s.days, i].sort(); save(); draw(); },
      }, d.slice(0, 1))))),
    ] : []),
  ], footer);
}

function hostRow(label, list, save, draw) {
  const input = h("input", { type: "text", placeholder: "Add a website" });
  const add = () => {
    const host = input.value.trim().toLowerCase().replace(/^https?:\/\//, "").replace(/^www\./, "").split("/")[0];
    if (host.includes(".") && !list.includes(host)) { list.push(host); save(); draw(); }
  };
  return h("div", { class: "row", style: "display:block" },
    h("div", { class: "notice", style: "margin-bottom:6px" }, label),
    list.map((host) => h("div", { style: "display:flex;align-items:center;gap:8px;padding:4px 0" }, h("div", { class: "grow" }, host),
      h("button", { class: "btn small secondary", onclick: () => { list.splice(list.indexOf(host), 1); save(); draw(); } }, "Remove"))),
    h("div", { style: "display:flex;gap:8px;margin-top:6px" }, input, h("button", { class: "btn small", onclick: add }, "Add")));
}

function appsPage(child, p, apps, save) {
  const back = () => open(() => childPage(child.id));
  const ruleOf = (pkg) => (p.apps.blocked.includes(pkg) ? "blocked" : p.apps.alwaysAllowed.includes(pkg) ? "always" : p.apps.limits[pkg] != null ? "limit" : "normal");
  const setRule = (pkg, rule, mins) => {
    p.apps.blocked = p.apps.blocked.filter((x) => x !== pkg);
    p.apps.alwaysAllowed = p.apps.alwaysAllowed.filter((x) => x !== pkg);
    if (rule !== "limit") delete p.apps.limits[pkg];
    if (rule === "blocked") p.apps.blocked.push(pkg);
    if (rule === "always") p.apps.alwaysAllowed.push(pkg);
    if (rule === "limit") p.apps.limits[pkg] = mins || p.apps.limits[pkg] || 30;
    save(); draw();
  };
  const draw = () => show(nav("", back), h("h1", { class: "large" }, "Apps"),
    apps.length ? section(null, apps.map((a) => row(
      h("div", { class: "grow" }, h("div", {}, a.name), h("div", { class: "sub" }, a.waitingForApproval ? `${child.name} is asking to use it` : a.todayMinutes ? `${minutes(a.todayMinutes)} today` : "Not used today")),
      ruleOf(a.package) === "limit" ? h("select", { onchange: (e) => setRule(a.package, "limit", Number(e.target.value)) },
        Array.from({ length: 60 }, (_, k) => (k + 1) * 5).map((m) => h("option", { value: m, selected: p.apps.limits[a.package] === m }, minutes(m)))) : null,
      h("select", { onchange: (e) => setRule(a.package, e.target.value) },
        [["normal", "Allowed"], ["limit", "Time limit"], ["blocked", "Blocked"], ["always", "Always allowed"]].map(([v, t]) => h("option", { value: v, selected: ruleOf(a.package) === v }, t))))),
    "Always-allowed apps keep working during downtime and after the daily limit.")
      : section(null, [row(h("div", { class: "notice" }, "Apps appear here once an Android phone is linked. On iPhone, use Apple's Screen Time for app limits."))]));
  draw();
}

function alertsPage(childId) {
  const when = (a) => a.occurredAt || a.receivedAt;
  const list = state.alerts.filter((a) => !childId || a.childId === childId).sort((a, b) => when(b) - when(a));
  const groups = [];
  for (const a of list) {
    const d = new Date(a.occurredAt || a.receivedAt);
    const label = d.toDateString() === new Date().toDateString() ? "Today" : d.toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric" });
    if (groups.at(-1)?.label === label) groups.at(-1).items.push(a); else groups.push({ label, items: [a] });
  }
  const page = h("div", { class: childId ? "" : "top" }, childId ? nav("", () => open(() => childPage(childId))) : null, h("h1", { class: "large" }, "Alerts"),
    list.length ? groups.map((g) => section(g.label, g.items.map((a) => row(
      h("div", { class: "icon-box", style: `background:${a.level === "wellbeing" ? "#ff2d55" : a.level === "info" ? "#8e8e93" : "#ff9500"}` }, a.level === "wellbeing" ? "♥" : a.level === "info" ? "i" : "!"),
      h("div", { class: "grow" },
        h("div", { style: "display:flex;gap:8px" }, h("strong", { class: "grow" }, a.childName || "ReThink"), h("span", { class: "notice" }, new Date(a.occurredAt || a.receivedAt).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }))),
        h("div", {}, a.message),
        h("div", { class: "sub" }, [a.level === "wellbeing" ? "May be struggling" : a.level === "info" ? "Notice" : "Sent after a warning", a.deviceName].filter(Boolean).join(" · "))),
      h("button", { class: "btn small secondary", onclick: async () => { await api("DELETE", `/v1/alerts/${a.id}`); state.alerts = state.alerts.filter((x) => x.id !== a.id); childId ? alertsPage(childId) : render(); } }, "Delete")))))
      : section(null, [row(h("div", { class: "notice" }, "No alerts. You'll see a message here if a hurtful one is sent, or one suggests your child is struggling."))]));
  if (childId) { show(page); return; }
  return page;
}

function settingsPage() {
  const f = state.family;
  const err = errorBox();
  const inviteBox = h("div", { class: "row", hidden: true, style: "display:block" });
  return h("div", { class: "top" }, h("h1", { class: "large" }, "Settings"),
    f ? section(null, [row(avatar(f.me.name, "indigo", 56), h("div", { class: "grow" }, h("div", { style: "font-weight:600;font-size:20px" }, f.me.name), h("div", { class: "sub" }, f.me.email))),
      buttonRow("Change Password", changePasswordDialog)]) : null,
    section(f?.family?.name || "Family", [
      ...(f?.parents || []).map((p) => row(h("div", { class: "grow" }, p.name), h("div", { class: "value" }, p.role === "organiser" ? "Organiser" : "Parent"))),
      buttonRow("Invite a Parent", async () => {
        const r = await api("POST", "/v1/family/invites");
        inviteBox.hidden = false;
        inviteBox.replaceChildren(h("div", { class: "key" }, r.code),
          h("p", { class: "notice", style: "text-align:center;margin:0 16px 12px" }, "They create a ReThink account, then enter this code under Settings › Join a Family. It works once, for 7 days."));
      }),
      inviteBox,
      buttonRow("Join a Family", joinDialog),
    ]),
    section(null, [buttonRow("Sign Out", signOut), buttonRow("Delete Account", deleteDialog, true)]), err);
}

function promptDialog(title, text, fields, submitLabel, run, danger) {
  const err = errorBox();
  const dlg = h("dialog", {}, h("form", {
    class: "inner",
    onsubmit: async (e) => {
      e.preventDefault();
      try { await run(...fields.map((f) => f.value)); dlg.close(); dlg.remove(); } catch (e2) { showError(err, e2); }
    },
  }, h("h1", { class: "large", style: "font-size:28px" }, title), text ? h("p", { class: "notice" }, text) : null,
  section(null, fields.map((f) => row(f))), err,
  h("div", { class: "buttons" }, h("button", { class: "btn secondary", type: "button", onclick: () => { dlg.close(); dlg.remove(); } }, "Cancel"),
    h("button", { class: "btn" + (danger ? " danger" : ""), type: "submit" }, submitLabel))));
  document.body.append(dlg);
  dlg.showModal();
  fields[0]?.focus();
}

function changePasswordDialog() {
  promptDialog("Change Password", "You'll stay signed in here and be signed out everywhere else.",
    [h("input", { type: "password", placeholder: "Current password", autocomplete: "current-password" }), h("input", { type: "password", placeholder: "New password (8 or more characters)", autocomplete: "new-password" })],
    "Save", (current, password) => api("POST", "/v1/me/password", { current, password }));
}

function joinDialog() {
  promptDialog("Join a Family", "Enter the invite code another parent made. You'll leave your current family.",
    [h("input", { type: "text", placeholder: "XXXX-XXXX", autocomplete: "off" })], "Join",
    async (code) => { await api("POST", "/v1/family/join", { code }); await refresh(); render(); });
}

function deleteDialog() {
  promptDialog("Delete Account", "If you're the only parent in your family, your children, their linked phones, alerts and screen time are deleted too. This can't be undone.",
    [h("input", { type: "password", placeholder: "Password", autocomplete: "current-password" })], "Delete",
    async (password) => { await api("DELETE", "/v1/me", { password }); signOut(); }, true);
}

refresh();
render();
