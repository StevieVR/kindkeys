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

// How the next page arrives: "push" slides in from the right, "pop" from the left, "fade" fades in, "tab" fades
// up under a tab bar (or a computer's sidebar) that stays put, "reveal" fades up over its loading shapes, null shows
// it at once (a refresh). Set just before the page changes, used by the next show().
let move = null;
/** When the page now arriving will be in place (performance.now() time): it isn't drawn again before then. */
let settled = 0;
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
// Safari on iPhone only shows :active (a button sinking as you press it) on pages that listen for touches.
document.addEventListener("touchstart", () => {}, { passive: true });
const IOS_EASE = "cubic-bezier(0.32, 0.72, 0, 1)";
/** A computer's screen: a sidebar on the left instead of the tab bar, an overview, and child pages in two columns. */
const wide = matchMedia("(min-width: 1000px)");

function show(...kids) {
  let parts = kids.flat().filter((k) => k !== null && k !== undefined && k !== false);
  // The tab bar isn't drawn again with the page: it's the same bar each time, kept outside it, so the tab you
  // tap stays where it is while its pill slides over.
  const withTabs = !!bar && parts.includes(bar.nav);
  if (withTabs) parts = parts.filter((p) => p !== bar.nav);
  // Loading shapes giving way to what they stood for ("unveil"): the page is put in their place at once, under them,
  // and they fade off it. They're built from the real boxes, so the cards stay where they are and only what's in
  // them comes through, with nothing moving and no moment where the page looks faded. However the page was drawn.
  const shapes = (el) => el instanceof Element && (el.matches(".skeleton") || !!el.querySelector(".skeleton"));
  const unveil = !!$app.querySelector(".skeleton") && !parts.some(shapes) && (!move || move === "reveal");
  const m = unveil ? "unveil" : move;
  move = null;
  const animate = !!m && !reduceMotion.matches && !!$app.animate;
  const focusWas = focusKey(document.activeElement);
  if (animate) leave(m);
  $app.replaceChildren(...parts);
  sidebar();
  refocus(focusWas);
  // Numbers marked to count up (the overview's, the first time it's shown) count from 0 to their value; after that, a
  // number that's changed while you look (more screen time, a new request) rolls its changed digits into place.
  for (const el of $app.querySelectorAll("[data-count]")) countUp(el, Number(el.dataset.count), el.dataset.unit === "min" ? minutes : String);
  for (const el of $app.querySelectorAll(".num[data-key]")) {
    const was = shownNumbers.get(el.dataset.key), now = el.textContent;
    shownNumbers.set(el.dataset.key, now);
    if (was !== undefined && was !== now && !el.hasAttribute("data-count")) rollDigits(el, was);
  }
  if (bar) {
    const appears = withTabs && bar.nav.hidden;
    bar.nav.hidden = !withTabs;
    if (appears && animate && m !== "tab") bar.nav.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 300, easing: "ease-out" });
  }
  if (!animate) return quietly();
  if (m === "unveil") { settled = performance.now() + UNVEIL; return; }
  const from = m === "push" ? "translateX(32px)" : m === "pop" ? "translateX(-32px)" : m === "tab" ? "translateY(16px)" : m === "reveal" ? "translateY(4px)" : "translateY(10px)";
  // The new page waits for the old one to be gone (see leave()), so the two are never on the screen together. A
  // page taking the place of its loading shapes ("reveal") fades up as they fade away: they're only grey shapes.
  const timing = m === "reveal" ? { duration: 260, easing: "ease-out" }
    : { duration: m === "tab" ? 360 : 380, delay: GONE, easing: m === "tab" ? "cubic-bezier(.2, .8, .2, 1)" : IOS_EASE, fill: "backwards" };
  settled = performance.now() + (timing.delay || 0) + timing.duration;
  // Each part moves by itself rather than the whole page, as it always has.
  for (const el of parts) if (el instanceof Element) el.animate([{ opacity: 0, transform: from }, { opacity: 1, transform: "none" }], timing);
}

/** What the keyboard is on, told apart from the rest of the page, so it can be found again once the page is drawn anew. */
function focusKey(el) {
  if (!el || el === document.body || !($app.contains(el) || side?.contains(el))) return null;
  return [el.tagName, el.id, el.dataset.shade, el.dataset.alert, el.dataset.request, el.getAttribute("aria-label"), el.textContent.trim().slice(0, 60)].join("|");
}
/**
 * After the page is drawn again (a filter chosen, a switch turned, the family's news fetched), the keyboard goes back
 * to what it was on rather than to the top of the page. On a new page, it goes to the page's title, where a screen
 * reader then starts reading.
 */
function refocus(key) {
  const now = document.activeElement;
  if (!key || (now && now !== document.body && now.isConnected && !now.closest(".leaving"))) return;
  const same = [...$app.querySelectorAll("button, a, input, select, [tabindex]"), ...(side?.querySelectorAll("button") || [])].find((el) => focusKey(el) === key);
  const title = same || $app.querySelector("h1, h2");
  if (!title) return;
  if (!same) title.tabIndex = -1;
  title.focus({ preventScroll: true });
}

/**
 * A page drawn again in place (the family's news fetched every so often) looks just as it did: what the pointer is
 * over is shown hovered at once, rather than starting from rest and sliding out again (the pictures on the screen
 * time card, the cards stacked behind requests, a card's lifted shadow).
 */
let quietTimer = 0, pointer = null;
addEventListener("pointermove", (e) => { pointer = e.pointerType === "mouse" ? [e.clientX, e.clientY] : null; }, { passive: true });
document.addEventListener("mouseout", (e) => { if (!e.relatedTarget) pointer = null; });
function quietly() {
  $app.classList.add("redrawn");
  // The browser only sees the pointer over the new cards a moment later, so until then they're marked hovered.
  const held = [];
  for (let el = pointer && document.elementFromPoint(...pointer); el && el !== $app; el = el.parentElement) {
    if (el.matches(".stat, .stack, .child-card")) el.classList.add("hover"), held.push(el);
  }
  cancelAnimationFrame(quietTimer);
  quietTimer = requestAnimationFrame(() => { quietTimer = requestAnimationFrame(() => $app.classList.remove("redrawn")); });
  // The browser only works out what a still pointer is over when it next moves, so the cards stay marked hovered
  // till then: otherwise the children's pictures slide together and apart again under a pointer that never moved.
  removeEventListener("pointermove", letGo, true);
  letGo = () => { for (const el of held) el.classList.remove("hover"); };
  if (held.length) addEventListener("pointermove", letGo, { capture: true, once: true });
}
let letGo = () => {};

/**
 * The page being left goes too, rather than vanishing: a copy of it, where it is on the screen, fades out (and
 * slides a little the other way when pages move sideways) in the moment before the new one comes. The copy can't
 * be clicked, and there's only ever one: a page left while the last is still going takes its place at once.
 */
/** How long anything closing takes to go (a page, a dialog and its shade, a menu, a toast), so all go together. */
const CLOSE = 160;
const GONE = CLOSE; // the old page; the new one starts when it's gone
const UNVEIL = 380; // loading shapes fading off the page they stood for (see show())
let ghost = null;
function leave(m) {
  ghost?.remove();
  ghost = null;
  if (!$app.firstChild) return;
  const r = $app.getBoundingClientRect();
  ghost = h("div", { class: "leaving", "aria-hidden": "true",
    style: `left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${Math.min(r.height, innerHeight - r.top)}px` }, ...$app.childNodes);
  ghost.inert = true;
  document.body.append(ghost);
  const to = m === "push" ? "translateX(-16px)" : m === "pop" ? "translateX(16px)" : m === "tab" ? "translateY(-6px)" : "none";
  const g = ghost, a = g.animate([{ opacity: 1, transform: "none" }, { opacity: 0, transform: to }],
    m === "unveil" ? { duration: UNVEIL, easing: "cubic-bezier(.3, 0, .2, 1)", fill: "forwards" } : { duration: GONE, easing: "ease-in", fill: "forwards" });
  a.onfinish = a.oncancel = () => { g.remove(); if (ghost === g) ghost = null; };
}

async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: { "Content-Type": "application/json", ...(state.token ? { Authorization: "Bearer " + state.token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  }).catch(() => { throw new Error("Couldn't reach ReThink. Check your internet connection and try again."); });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401 && state.token && !path.startsWith("/v1/auth")) { signOut(); throw new Error("Please sign in again."); }
  // After a few wrong tries, the server wants Cloudflare's "not a robot" check before the next one.
  if (res.status === 428 && data.captcha && body !== undefined) {
    const answer = await robotCheck(data.captcha, data.error);
    if (!answer) throw new Error(data.error);
    return api(method, path, { ...body, captcha: answer });
  }
  if (!res.ok) throw new Error(data.error || (res.status >= 500 ? "ReThink isn't working right now. Try again in a minute." : `Something went wrong (${res.status}).`));
  return data;
}

let turnstileReady = null;
/** Cloudflare Turnstile's script, loaded only the first time the check is needed. */
function loadTurnstile() {
  turnstileReady ??= new Promise((resolve, reject) => {
    const s = h("script", { src: "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit", async: true });
    s.onload = () => resolve(window.turnstile);
    s.onerror = () => { turnstileReady = null; reject(new Error("The check couldn't load. Check your connection and try again.")); };
    document.head.append(s);
  });
  return turnstileReady;
}

/** Shows Cloudflare's "not a robot" check in a dialog. Resolves with its answer, or null if it's cancelled. */
function robotCheck(siteKey, message) {
  return new Promise((resolve, reject) => {
    let widget = null;
    const finish = (value) => {
      if (widget !== null) try { window.turnstile.remove(widget); } catch {}
      dismiss(dlg);
      resolve(value);
    };
    const box = h("div", { class: "turnstile" });
    const dlg = h("dialog", { class: "alert", role: "alertdialog", "aria-labelledby": "robot-title", oncancel: (e) => { e.preventDefault(); finish(null); } },
      h("div", { class: "inner" }, h("h2", { id: "robot-title" }, "Quick Check"), h("p", {}, message), box,
        h("div", { class: "buttons stacked" }, h("button", { class: "btn secondary", type: "button", onclick: () => finish(null) }, "Cancel"))));
    document.body.append(dlg);
    dlg.showModal();
    loadTurnstile().then((t) => {
      widget = t.render(box, {
        sitekey: siteKey,
        theme: document.documentElement.dataset.theme === "dark" ? "dark" : "light",
        callback: (answer) => finish(answer),
        "error-callback": () => { box.after(h("p", { class: "error" }, "The check didn't work. Try again.")); },
      });
    }).catch((e) => { dismiss(dlg); reject(e); });
  });
}

// Outline icons from Lucide (lucide-static 1.88.0, ISC licence, see /licenses/Lucide-LICENSE.txt). Generated; do not edit.
const ICONS = {
  "users": '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" /><path d="M16 3.128a4 4 0 0 1 0 7.744" /><path d="M22 21v-2a4 4 0 0 0-3-3.87" /><circle cx="9" cy="7" r="4" />',
  "user": '<path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2" /><circle cx="12" cy="7" r="4" />',
  "bell": '<path d="M10.268 21a2 2 0 0 0 3.464 0" /><path d="M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326" />',
  "settings": '<path d="M9.671 4.136a2.34 2.34 0 0 1 4.659 0 2.34 2.34 0 0 0 3.319 1.915 2.34 2.34 0 0 1 2.33 4.033 2.34 2.34 0 0 0 0 3.831 2.34 2.34 0 0 1-2.33 4.033 2.34 2.34 0 0 0-3.319 1.915 2.34 2.34 0 0 1-4.659 0 2.34 2.34 0 0 0-3.32-1.915 2.34 2.34 0 0 1-2.33-4.033 2.34 2.34 0 0 0 0-3.831A2.34 2.34 0 0 1 6.35 6.051a2.34 2.34 0 0 0 3.319-1.915" /><circle cx="12" cy="12" r="3" />',
  "hourglass": '<path d="M5 22h14" /><path d="M5 2h14" /><path d="M17 22v-4.172a2 2 0 0 0-.586-1.414L12 12l-4.414 4.414A2 2 0 0 0 7 17.828V22" /><path d="M7 2v4.172a2 2 0 0 0 .586 1.414L12 12l4.414-4.414A2 2 0 0 0 17 6.172V2" />',
  "check": '<path d="M20 6 9 17l-5-5" />',
  "layout-grid": '<rect width="7" height="7" x="3" y="3" rx="1" /><rect width="7" height="7" x="14" y="3" rx="1" /><rect width="7" height="7" x="14" y="14" rx="1" /><rect width="7" height="7" x="3" y="14" rx="1" />',
  "triangle-alert": '<path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3" /><path d="M12 9v4" /><path d="M12 17h.01" />',
  "message-square": '<path d="M22 17a2 2 0 0 1-2 2H6.828a2 2 0 0 0-1.414.586l-2.202 2.202A.71.71 0 0 1 2 21.286V5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2z" />',
  "heart": '<path d="M2 9.5a5.5 5.5 0 0 1 9.591-3.676.56.56 0 0 0 .818 0A5.49 5.49 0 0 1 22 9.5c0 2.29-1.5 4-3 5.5l-5.492 5.313a2 2 0 0 1-3 .019L5 15c-1.5-1.5-3-3.2-3-5.5" />',
  "navigation": '<path d="M10.03 15.76a3 3 0 0 0-1.8-1.8l-5.71-2.08a1 1 0 0 1 .1-1.8l17-7a1 1 0 0 1 1.3 1.3l-7 17a1 1 0 0 1-1.86-.04z" />',
  "ban": '<circle cx="12" cy="12" r="10" /><path d="m4.9 4.9 14.2 14.2" />',
  "history": '<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8" /><path d="M3 3v5h5" /><path d="M12 7v5l4 2" />',
  "activity": '<path d="M22 12h-2.48a2 2 0 0 0-1.93 1.46l-2.35 8.36a.25.25 0 0 1-.48 0L9.24 2.18a.25.25 0 0 0-.48 0l-2.35 8.36A2 2 0 0 1 4.49 12H2" />',
  "calendar-clock": '<path d="M16 14v2.2l1.6 1" /><path d="M16 2v4" /><path d="M21 7.5V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h3.5" /><path d="M3 10h5" /><path d="M8 2v4" /><circle cx="16" cy="16" r="6" />',
  "tv": '<path d="m17 2-5 5-5-5" /><rect width="20" height="15" x="2" y="7" rx="2" />',
  "car": '<path d="M19 17h2c.6 0 1-.4 1-1v-3c0-.9-.7-1.7-1.5-1.9C18.7 10.6 16 10 16 10s-1.3-1.4-2.2-2.3c-.5-.4-1.1-.7-1.8-.7H5c-.6 0-1.1.4-1.4.9l-1.4 2.9A3.7 3.7 0 0 0 2 12v4c0 .6.4 1 1 1h2" /><circle cx="7" cy="17" r="2" /><path d="M9 17h6" /><circle cx="17" cy="17" r="2" />',
  "music": '<path d="M9 18V5l12-2v13" /><circle cx="6" cy="18" r="3" /><circle cx="18" cy="16" r="3" />',
  "star": '<path d="M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z" />',
  "footprints": '<path d="M4 16v-2.38C4 11.5 2.97 10.5 3 8c.03-2.72 1.49-6 4.5-6C9.37 2 10 3.8 10 5.5c0 3.11-2 5.66-2 8.68V16a2 2 0 1 1-4 0Z" /><path d="M20 20v-2.38c0-2.12 1.03-3.12 1-5.62-.03-2.72-1.49-6-4.5-6C14.63 6 14 7.8 14 9.5c0 3.11 2 5.66 2 8.68V20a2 2 0 1 0 4 0Z" /><path d="M16 17h4" /><path d="M4 13h4" />',
  "moon": '<path d="M20.985 12.486a9 9 0 1 1-9.473-9.472c.405-.022.617.46.402.803a6 6 0 0 0 8.268 8.268c.344-.215.825-.004.803.401" />',
  "book-open": '<path d="M12 5v16" /><path d="M20.001 19A2 2 0 0 0 22 17V5a2 2 0 0 0-1.999-2L16 3.002A5 5 0 0 0 12 5a5 5 0 0 0-4-2H4a2 2 0 0 0-2 2v12a2 2 0 0 0 1.999 2H8a5 5 0 0 1 4 2 5 5 0 0 1 4-2z" />',
  "shield": '<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z" />',
  "shield-check": '<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z" /><path d="m9 12 2 2 4-4" />',
  "globe": '<circle cx="12" cy="12" r="10" /><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20" /><path d="M2 12h20" />',
  "smartphone": '<rect x="6" y="2" width="12" height="20" rx="2" ry="2" /><path d="M12 18h.01" />',
  "plus": '<path d="M5 12h14" /><path d="M12 5v14" />',
  "chevron-left": '<path d="m15 18-6-6 6-6" />',
  "chevron-right": '<path d="m9 18 6-6-6-6" />',
  "chevrons-up-down": '<path d="m7 15 5 5 5-5" /><path d="m7 9 5-5 5 5" />',
  "lock": '<rect width="18" height="11" x="3" y="11" rx="2" ry="2" /><path d="M7 11V7a5 5 0 0 1 10 0v4" />',
  "lock-open": '<rect width="18" height="11" x="3" y="11" rx="2" ry="2" /><path d="M7 11V7a5 5 0 0 1 9.9-1" />',
  "sun": '<circle cx="12" cy="12" r="4" /><path d="M12 2v2" /><path d="M12 20v2" /><path d="m4.93 4.93 1.41 1.41" /><path d="m17.66 17.66 1.41 1.41" /><path d="M2 12h2" /><path d="M20 12h2" /><path d="m6.34 17.66-1.41 1.41" /><path d="m19.07 4.93-1.41 1.41" />',
  "monitor": '<rect width="20" height="14" x="2" y="3" rx="2" /><line x1="8" x2="16" y1="21" y2="21" /><line x1="12" x2="12" y1="17" y2="21" />',
  "key-round": '<path d="M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z" /><circle cx="16.5" cy="7.5" r=".5" fill="currentColor" />',
  "server": '<rect width="20" height="8" x="2" y="2" rx="2" ry="2" /><rect width="20" height="8" x="2" y="14" rx="2" ry="2" /><line x1="6" x2="6.01" y1="6" y2="6" /><line x1="6" x2="6.01" y1="18" y2="18" />',
  "log-out": '<path d="m16 17 5-5-5-5" /><path d="M21 12H9" /><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />',
  "mail": '<path d="m22 7-8.991 5.727a2 2 0 0 1-2.009 0L2 7" /><rect x="2" y="4" width="20" height="16" rx="2" />',
  "qr-code": '<rect width="5" height="5" x="3" y="3" rx="1" /><rect width="5" height="5" x="16" y="3" rx="1" /><rect width="5" height="5" x="3" y="16" rx="1" /><path d="M21 16h-3a2 2 0 0 0-2 2v3" /><path d="M21 21v.01" /><path d="M12 7v3a2 2 0 0 1-2 2H7" /><path d="M3 12h.01" /><path d="M12 3h.01" /><path d="M12 16v.01" /><path d="M16 12h1" /><path d="M21 12v.01" /><path d="M12 21v-1" />',
  "clock": '<circle cx="12" cy="12" r="10" /><path d="M12 6v6l4 2" />',
  "trash-2": '<path d="M10 11v6" /><path d="M14 11v6" /><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6" /><path d="M3 6h18" /><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" />',
  "map": '<path d="M14.106 5.553a2 2 0 0 0 1.788 0l3.659-1.83A1 1 0 0 1 21 4.619v12.764a1 1 0 0 1-.553.894l-4.553 2.277a2 2 0 0 1-1.788 0l-4.212-2.106a2 2 0 0 0-1.788 0l-3.659 1.83A1 1 0 0 1 3 19.381V6.618a1 1 0 0 1 .553-.894l4.553-2.277a2 2 0 0 1 1.788 0z" /><path d="M15 5.764v15" /><path d="M9 3.236v15" />',
  "map-pin": '<path d="M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0" /><circle cx="12" cy="10" r="3" />',
  "x": '<path d="M18 6 6 18" /><path d="m6 6 12 12" />',
  "minus": '<path d="M5 12h14" />',
  "square": '<rect width="14" height="14" x="5" y="5" rx="2" />',
  "restore": '<rect width="12" height="12" x="4" y="8" rx="2" /><path d="M8 8V6a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-2" />',
  "circle": '<circle cx="12" cy="12" r="10" />',
  "badge-check": '<path d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76" /><path d="m16 9-5.5 5.5L8 12" />',
  "volume-2": '<path d="M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z" /><path d="M16 9a5 5 0 0 1 0 6" /><path d="M19.364 18.364a9 9 0 0 0 0-12.728" />',
  "search": '<path d="m21 21-4.34-4.34" /> <circle cx="11" cy="11" r="8" />',
  "inbox": '<polyline points="22 12 16 12 14 15 10 15 8 12 2 12" /> <path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11" />',
  "siren": '<path d="M7 18v-6a5 5 0 1 1 10 0v6" /> <path d="M5 21a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-1a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2z" /> <path d="M21 12h1" /> <path d="M18.5 4.5 18 5" /> <path d="M2 12h1" /> <path d="M12 2v1" /> <path d="m4.929 4.929.707.707" /> <path d="M12 12v6" />',
  "shapes": '<path d="M8.3 10a.7.7 0 0 1-.626-1.079L11.4 3a.7.7 0 0 1 1.198-.043L16.3 8.9a.7.7 0 0 1-.572 1.1Z" /> <rect x="3" y="14" width="7" height="7" rx="1" /> <circle cx="17.5" cy="17.5" r="3.5" />',
  "download": '<path d="M12 15V3" /> <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" /> <path d="m7 10 5 5 5-5" />',
  "file-text": '<path d="M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z" /> <path d="M14 2v5a1 1 0 0 0 1 1h5" /> <path d="M10 9H8" /> <path d="M16 13H8" /> <path d="M16 17H8" />',
  "house": '<path d="M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8" /> <path d="M3 10a2 2 0 0 1 .709-1.528l7-6a2 2 0 0 1 2.582 0l7 6A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" />',
  "bookmark": '<path d="m19 21-7-4-7 4V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16z" />',
  "share": '<path d="M12 2v13" /><path d="m16 6-4-4-4 4" /><path d="M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8" />',
  "trash": '<path d="M3 6h18" /><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6" /><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" /><path d="M10 11v6" /><path d="M14 11v6" />',
  "thumbs-up": '<path d="M7 10v12" /><path d="M15 5.88 14 10h5.83a2 2 0 0 1 1.92 2.56l-2.33 8A2 2 0 0 1 17.5 22H4a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2h2.76a2 2 0 0 0 1.79-1.11L12 2a3.13 3.13 0 0 1 3 3.88Z" />',
  "thumbs-down": '<path d="M17 14V2" /><path d="M9 18.12 10 14H4.17a2 2 0 0 1-1.92-2.56l2.33-8A2 2 0 0 1 6.5 2H20a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-2.76a2 2 0 0 0-1.79 1.11L12 22a3.13 3.13 0 0 1-3-3.88Z" />',
  "message-square-warning": '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" /><path d="M12 7v2" /><path d="M12 13h.01" />',
  "pill": '<path d="m10.5 20.5 10-10a4.95 4.95 0 1 0-7-7l-10 10a4.95 4.95 0 1 0 7 7Z" /><path d="m8.5 8.5 7 7" />',
  "utensils": '<path d="M3 2v7c0 1.1.9 2 2 2h4a2 2 0 0 0 2-2V2" /><path d="M7 2v20" /><path d="M21 15V2a5 5 0 0 0-5 5v6c0 1.1.9 2 2 2h3Zm0 0v7" />',
  "eye-off": '<path d="M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49" /><path d="M14.084 14.158a3 3 0 0 1-4.242-4.242" /><path d="M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143" /><path d="m2 2 20 20" />',
  image: '<rect width="18" height="18" x="3" y="3" rx="2" ry="2" /><circle cx="9" cy="9" r="2" /><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21" />',
  "image-off": '<path d="m2 2 20 20" /><path d="M10.41 10.41a2 2 0 1 1-2.83-2.83" /><path d="M13.5 13.5 6 21" /><path d="m18 12 3 3" /><path d="M3.59 3.59A1.99 1.99 0 0 0 3 5v14a2 2 0 0 0 2 2h14c.55 0 1.052-.22 1.41-.59" /><path d="M21 15V5a2 2 0 0 0-2-2H9" />',
  "user-x": '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" /><circle cx="9" cy="7" r="4" /><path d="m17 8 5 5" /><path d="m22 8-5 5" />',
  "swords": '<path d="M14.5 17.5 3 6V3h3l11.5 11.5" /><path d="m13 19 6-6" /><path d="m16 16 4 4" /><path d="m19 21 2-2" /><path d="M14.5 6.5 18 3h3v3l-3.5 3.5" /><path d="m5 14 4 4" /><path d="m7 17-3 3" /><path d="m3 19 2 2" />',
  "check-check": '<path d="M18 6 7 17l-5-5" /><path d="m22 10-7.5 7.5L13 16" />',
  "arrow-up-down": '<path d="m21 16-4 4-4-4" /><path d="M17 20V4" /><path d="m3 8 4-4 4 4" /><path d="M7 4v16" />',
  "hand": '<path d="M18,11 L18,6 C18,4.895,17.105,4,16,4 C14.895,4,14,4.895,14,6" /><path d="M14,10 L14,4 C14,2.895,13.105,2,12,2 C10.895,2,10,2.895,10,4 L10,6" /><path d="M10,10.5 L10,6 C10,4.895,9.105,4,8,4 C6.895,4,6,4.895,6,6 L6,14" /><path d="M18,8 C18,6.895,18.895,6,20,6 C21.105,6,22,6.895,22,8 L22,14 C22,18.418,18.418,22,14,22 L12,22 C9.2,22,7.5,21.14,6.01,19.66 L2.41,16.06 C1.695,15.269,1.727,14.056,2.483,13.303 C3.238,12.55,4.451,12.523,5.24,13.24 L7,15" />',
};

const SVG = "http://www.w3.org/2000/svg";
/** An outline icon, drawn in the text colour. */
function glyph(name, size = 20, stroke = 2) {
  const svg = document.createElementNS(SVG, "svg");
  for (const [k, v] of Object.entries({ viewBox: "0 0 24 24", width: size, height: size, fill: "none", stroke: "currentColor",
    "stroke-width": stroke, "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true", class: "glyph" })) svg.setAttribute(k, v);
  svg.innerHTML = ICONS[name] || ICONS.circle; // ICONS is a fixed list in this file, never text from the server
  return svg;
}
const minutes = (m) => (m < 60 ? `${m} min` : m % 60 ? `${Math.floor(m / 60)} hr ${m % 60} min` : `${m / 60} hr`);
const ago = (ms) => {
  const s = (Date.now() - ms) / 1000;
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} hr ago`;
  // "yesterday", "3 days ago", as the apps say it, and a written-out date after a week (never 05/12, which reads two ways).
  if (s < 7 * 86400) return new Intl.RelativeTimeFormat(undefined, { numeric: "auto" }).format(-Math.round(s / 86400), "day");
  return new Date(ms).toLocaleDateString(undefined, { day: "numeric", month: "long" });
};
const count = (n, one, many = one + "s") => `${n} ${n === 1 ? one : many}`;
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
/** What a phone's protection being off means, in words. */
const PROTECTION_OFF = {
  keyboard: "ReThink Keyboard off", keyboardInUse: "ReThink Keyboard not used for a day", fullAccess: "Full Access off",
  guard: "ReThink Protection off", usageAccess: "Screen Time Access off", deviceAdmin: "Uninstall Protection off",
  location: "Location off", notifications: "Notifications off", webFilter: "Website Filter off",
  incoming: "Incoming Message Check off", photos: "Photo Checks off", autoTime: "Automatic date & time off", noDebugging: "Developer options on",
};
/** App categories a daily limit can be set for (Android's names), in the order they're shown. */
const CATEGORIES = [["game", "Games"], ["social", "Social"], ["video", "Video & TV"], ["audio", "Music & Audio"], ["image", "Photos"], ["news", "News"]];
/**
 * What an alert is about (the server sends it as a.category): its name, its icon, and what a parent can do, for a
 * message the child sent, one they got, or a search. The words are ReThink's own.
 */
const ALERT_TYPES = {
  bullying: { title: "Bullying", icon: "message-square-warning", tips: {
    sent: ["Talk with them calmly, in private. Ask what was going on before they sent it.",
      "Help them think about how it felt for the person who read it.",
      "Agree together on how to put it right, like saying sorry.",
      "If it keeps happening, their school may be able to help."],
    received: ["Tell them they're not in trouble, and that you're glad you know.",
      "They shouldn't reply. Keep the messages in case they're needed.",
      "Block and report the person in the app.",
      "If it's someone from school, let the school know."] } },
  mental_health: { title: "Mental Health", icon: "heart", tips: { any: [
    "Find a quiet time to check in. Ask how they've been feeling, and listen without judging.",
    "Take it seriously, even if it seems small or like a joke.",
    "If you think they may be in danger, call 112 or 999 now.",
    "Their doctor can help, and so can Samaritans, any time, on 116 123."] } },
  eating: { title: "Eating & Body Image", icon: "utensils", tips: { any: [
    "Ask gently how they feel about food and their body. Try not to comment on weight or looks.",
    "Keep talk of diets, and of good and bad foods, out of home.",
    "If you're worried, talk to their doctor. Eating disorders are easier to treat early."] } },
  sexual: { title: "Sexual Content", icon: "eye-off", tips: {
    sent: ["Talk calmly about what's OK to share, and that messages and pictures can be saved and passed on.",
      "Ask who they were talking to, and whether they know them in real life.",
      "Stay calm, so they'll come to you next time."],
    received: ["Ask whether they know the person, and how the message made them feel.",
      "Remind them they never have to reply, or send anything back.",
      "Block and report anyone who sends sexual messages to a child."],
    search: ["Talk openly about what they were looking for, and answer their questions honestly for their age.",
      "The Website Filter can block adult sites."] } },
  drugs: { title: "Drugs & Alcohol", icon: "pill", tips: { any: [
    "Ask what they know and what they've heard from friends, without lecturing.",
    "Be honest about the risks, and let them know they can always call you for a lift, no questions asked.",
    "Look out for other changes, in friends, sleep, mood or money."] } },
  violence: { title: "Violence", icon: "swords", tips: { any: [
    "Ask what was said, and whether anyone could be hurt.",
    "If someone was threatened or a weapon was mentioned, take it seriously: tell the school, or the police.",
    "Help them find other ways to deal with anger, like walking away or talking to you."] } },
  grooming: { title: "Predators", icon: "user-x", tips: { any: [
    "Ask how they know this person. An adult who flatters them, asks for secrets or pictures, or wants to talk somewhere private is a warning sign.",
    "Make sure they know they're not in trouble for telling you.",
    "Keep the messages, block the person, and report them to the app and to the police."] } },
  nudity: { title: "Nudity", icon: "image-off", tips: { any: [
    "The picture stayed on their phone. ReThink only tells you it may show nudity.",
    "Talk calmly about why sharing pictures like this is risky, even with someone they trust.",
    "If an adult asked for it, or it's being passed around, tell the police."] } },
  sos: { title: "SOS", icon: "siren", tips: { any: [
    "Call them now.",
    "If you can't reach them and you're worried, call 112 or 999.",
    "Where they were when they pressed it is on the map."] } },
  places: { title: "Places", icon: "map-pin", tips: {} },
  notice: { title: "Notice", icon: "shield", tips: {} },
};
/** An alert with what it's about, worked out as the server does when it didn't say, so a notice is never called Bullying. */
function withCategory(a) {
  if (ALERT_TYPES[a.category]) return a;
  const c = a.level === "sos" || a.kind === "sos" ? "sos" : a.kind === "place" ? "places" : a.kind === "photo" ? "nudity"
    : a.level === "info" ? "notice" : a.level === "wellbeing" ? "mental_health" : "bullying";
  return { ...a, category: c };
}
const alertType = (a) => ALERT_TYPES[a.category] || ALERT_TYPES.notice;
/** Which way it went: something the child sent, something they got, a search, or no message at all (ReThink's own notices, places, SOS). */
const alertWay = (a) => (a.kind === "incoming" ? "received" : a.kind === "search" ? "search"
  : a.level === "info" || a.level === "sos" || a.kind === "sos" || a.kind === "place" ? "event" : "sent");
const alertTips = (a) => { const t = alertType(a).tips; return t[alertWay(a)] || t.any || t.sent || []; };
/** Where it happened and who with, in words: "Message to Sam in WhatsApp", "Search in Chrome". */
function alertWhere(a) {
  const app = a.appName ? ` in ${a.appName}` : "";
  if (a.level === "sos") return "Pressed SOS";
  if (a.kind === "place") return "Places";
  if (a.kind === "search") return `Search${app}`;
  if (a.kind === "incoming") return `Message${a.recipient ? ` from ${a.recipient}` : ""}${app}`;
  if (a.kind === "photo") return `Photo${app}`;
  if (a.level === "info") return a.deviceName || "Notice";
  return `Message${a.recipient ? ` to ${a.recipient}` : ""}${app}`;
}
const alertTime = (a) => a.occurredAt || a.receivedAt;
/** A map icon that shows a place on ReThink's own map (where SOS was pressed, say), not in another app. */
const mapLink = (lat, lon, title, at, sos) => h("button", {
  type: "button", class: "btn small secondary icon-only", title: "Show on Map", "aria-label": "Show on Map",
  onclick: (e) => { e.stopPropagation(); goMap({ pin: { lat, lon, title, at, sos: !!sos } }); },
}, glyph("map", 18, 2));

/**
 * A person's picture: their profile picture if they have one, otherwise the default contact picture, a white
 * silhouette on grey. `who` is a name, or a parent or child ({ name, photo }); `url` shows a picture not saved yet.
 */
function avatar(who, size = 40, url) {
  const name = typeof who === "string" ? who : who?.name, photo = typeof who === "object" ? who?.photo : null;
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 100 100");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = '<circle cx="50" cy="40" r="18" fill="#fff"/><ellipse cx="50" cy="96" rx="35" ry="31" fill="#fff"/>';
  const el = h("div", { class: "avatar", style: `width:${size}px;height:${size}px`, title: name || "" }, svg);
  const put = (src, fade) => {
    const img = h("img", { src, alt: "" });
    el.replaceChildren(img);
    if (fade && !still()) img.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 220, easing: "ease-out" });
  };
  if (url) put(url);
  else if (photo && photoReady.has(photo)) put(photoReady.get(photo)); // drawn again: there at once
  else if (photo) photoUrl(photo).then((u) => u && put(u, true));
  return el;
}
/** An app's icon on the child's phone (sent by their phone), fetched once and kept. */
const iconReady = new Map(), iconLoading = new Map();
function iconUrl(pkg) {
  if (!iconLoading.has(pkg)) {
    iconLoading.set(pkg, fetch(`/v1/icons/${encodeURIComponent(pkg)}`, { headers: { Authorization: "Bearer " + state.token } })
      .then((r) => (r.ok ? r.blob() : null)).then((b) => {
        if (!b) return null;
        const u = URL.createObjectURL(b);
        iconReady.set(pkg, u);
        return u;
      }).catch(() => { iconLoading.delete(pkg); return null; }));
  }
  return iconLoading.get(pkg);
}
/**
 * An alert's picture, like Bark's: the app it happened in, with the child's picture on its corner. With no app
 * (an SOS, a place) it's the alert type's icon instead.
 */
function alertMark(a, size = 44) {
  const t = alertType(a);
  const tile = h("div", { class: "app-tile" + (a.level === "sos" ? " sos" : ""), style: `width:${size}px;height:${size}px;border-radius:${Math.round(size * 0.24)}px` },
    glyph(t.icon, Math.round(size * 0.46), 2.1));
  if (a.appIcon && a.appPackage) {
    const put = (src, fade) => {
      const img = h("img", { src, alt: "" });
      tile.replaceChildren(img);
      tile.classList.add("has-icon");
      if (fade && !still()) img.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 200, easing: "ease-out" });
    };
    if (iconReady.has(a.appPackage)) put(iconReady.get(a.appPackage));
    else iconUrl(a.appPackage).then((u) => u && put(u, true));
  }
  const kid = a.childName ? avatar({ name: a.childName, photo: a.childPhoto }, Math.round(size * 0.48)) : null;
  return h("div", { class: "alert-mark", style: `width:${size}px;height:${size}px`, title: a.appName || t.title }, tile, kid);
}
/** Pictures fetched, by id (a picture's id changes with the picture, so what an id shows never does). */
const photoReady = new Map(), photoLoading = new Map();
function photoUrl(id) {
  if (!photoLoading.has(id)) {
    photoLoading.set(id, fetch(`/v1/photos/${id}`, { headers: { Authorization: "Bearer " + state.token } })
      .then((r) => (r.ok ? r.blob() : null)).then((b) => {
        if (!b) { photoLoading.delete(id); return null; }
        const u = URL.createObjectURL(b);
        photoReady.set(id, u);
        return u;
      }).catch(() => { photoLoading.delete(id); return null; }));
  }
  return photoLoading.get(id);
}
/**
 * A chosen picture made small here before it's sent: the middle square, 256 pixels across, as a JPEG small
 * enough for the server (under 45 KB). Returns { url, data } (data: base64 without the data: prefix).
 */
async function shrinkPhoto(file) {
  const bmp = await createImageBitmap(file, { imageOrientation: "from-image" });
  const side = Math.min(bmp.width, bmp.height), out = 256;
  const canvas = h("canvas", { width: out, height: out });
  const g = canvas.getContext("2d");
  g.imageSmoothingQuality = "high";
  g.drawImage(bmp, (bmp.width - side) / 2, (bmp.height - side) / 2, side, side, 0, 0, out, out);
  bmp.close?.();
  for (const q of [0.85, 0.75, 0.65, 0.5]) {
    const url = canvas.toDataURL("image/jpeg", q), data = url.slice(url.indexOf(",") + 1);
    if (data.length * 0.75 < 45_000) return { url, data };
  }
  throw new Error("That picture is too detailed to use. Try another.");
}
/** A row's icon: a dark symbol on a soft grey tile, the same grey for every row. */
const icon = (name) => h("div", { class: "icon-box" }, glyph(name, 18, 2.2));
const section = (header, rows, footer) => h("div", { class: "section" }, header ? h("div", { class: "header", role: "heading", "aria-level": "2" }, header) : null,
  h("div", { class: "list" }, rows), footer ? h("div", { class: "footer" }, footer) : null);
function row(...kids) {
  const r = h("div", { class: "row" + (kids[0]?.classList?.contains("icon-box") ? " icon" : "") }, kids);
  // A switch is named by its row's words, for screen readers.
  const sw = r.querySelector("input.switch:not([aria-label])");
  const words = r.querySelector(".grow");
  if (sw && words) sw.setAttribute("aria-label", words.textContent);
  for (const pk of r.querySelectorAll("button.picker")) if (words) {
    words.id ||= newId();
    pk.setAttribute("aria-labelledby", `${words.id} ${pk.firstChild.id}`);
  }
  return r;
}
/** A row that's a button opens with Enter or Space as well, as a real button does (not for a box or switch inside it). */
const pressKey = (e) => { if ((e.key === "Enter" || e.key === " ") && e.target === e.currentTarget) { e.preventDefault(); e.currentTarget.click(); } };
const linkRow = (onclick, ...kids) => h("div", { class: "row link" + (kids[0]?.classList?.contains("icon-box") ? " icon" : ""), onclick, onkeydown: pressKey, tabindex: 0, role: "button" }, kids);
const buttonRow = (label, onclick, destructive, iconName) => h("div", { class: "row button" + (destructive ? " destructive" : "") + (iconName ? " icon" : ""), onclick, onkeydown: pressKey, tabindex: 0, role: "button" },
  iconName ? icon(iconName) : null, label);
/**
 * A switch. When flipping it draws the page again (to show more rows, say), the new switch carries on the slide
 * from where the old one was, rather than appearing already flipped.
 */
const toggle = (checked, onchange) => h("input", { type: "checkbox", role: "switch", class: "switch", checked, onchange: (e) => {
  const was = e.target, label = was.closest(".row")?.textContent;
  const before = new Set([...(was.closest(".list")?.children || [])].map((r) => r.textContent));
  onchange(was.checked);
  if (was.isConnected || label == null || reduceMotion.matches) return;
  const now = [...document.querySelectorAll("input.switch")].find((x) => x.checked === was.checked && x.closest(".row")?.textContent === label);
  if (!now) return;
  slideSwitch(now, was.checked);
  // Rows the switch brought in (the times for Downtime, say) fade in under it rather than appearing at once.
  let k = 0;
  for (const r of now.closest(".list")?.children || []) if (!before.has(r.textContent)) {
    r.animate([{ opacity: 0, transform: "translateY(-6px)" }, { opacity: 1, transform: "none" }], { duration: 260, delay: 25 * k++, easing: "ease-out", fill: "backwards" });
  }
} });

/**
 * Slides a switch that's just been drawn already flipped from the other side, as if it were the one tapped.
 * Animated here rather than left to the CSS transition: a switch drawn a moment ago has no "before" for a
 * transition to start from, and Safari then shows it flipped at once.
 */
function slideSwitch(sw, on) {
  const css = getComputedStyle(document.documentElement), v = (name) => css.getPropertyValue(name).trim();
  const track = [v("--switch-off"), v("--switch-on")], thumb = ["#fff", v("--thumb-on")], x = ["translateX(0px)", "translateX(18px)"];
  const [a, b] = on ? [0, 1] : [1, 0];
  const ease = "cubic-bezier(.2, .8, .2, 1)";
  let knob = null;
  try { knob = sw.animate([{ transform: x[a], backgroundColor: thumb[a] }, { transform: x[b], backgroundColor: thumb[b] }], { duration: 280, easing: ease, pseudoElement: "::after" }); } catch { /* no pseudoElement */ }
  if (knob && knob.effect?.pseudoElement !== "::after") { knob.cancel(); knob = null; } // would have moved the whole switch
  if (!knob) return;
  sw.animate([{ backgroundColor: track[a] }, { backgroundColor: track[b] }], { duration: 200, easing: "ease" });
}
let uid = 0;
const newId = () => `id${++uid}`;

/** A soft pill showing what's chosen, with up-and-down arrows, that opens a menu or a ruler (below). */
function pill(words, opens) {
  const btn = h("button", { type: "button", class: "picker", "aria-haspopup": opens, "aria-expanded": "false" },
    h("span", { id: newId() }, words), glyph("chevrons-up-down", 15, 2.2));
  btn.say = (text) => { btn.firstChild.textContent = text; };
  return btn;
}

/**
 * Opens a card by a pill (a menu or a ruler): under it, or above it when there's more room there, lined up with
 * its right edge. It goes with a click elsewhere, Escape, the page scrolling or resizing, or focus leaving it.
 * done(how) runs once as it closes, with how it was closed: "away", "escape" or the card's own word. Returns
 * the function that closes it.
 */
function popover(btn, card, done) {
  card.classList.add("pop");
  (btn.closest("dialog") || document.body).append(card); // over a form, it has to be in the form's dialog to be on top
  const r = btn.getBoundingClientRect(), below = innerHeight - r.bottom - 12, above = r.top - 12;
  const up = below < Math.min(card.scrollHeight, 340) && above > below;
  card.style.maxHeight = `${Math.min(340, up ? above : below)}px`;
  card.classList.toggle("up", up);
  card.style.top = `${up ? r.top - 6 - card.offsetHeight : r.bottom + 6}px`;
  card.style.left = `${Math.max(8, Math.min(innerWidth - card.offsetWidth - 8, r.right - card.offsetWidth))}px`;
  // The card grows out of the pill: from a strip the pill's size, at the edge beside it, to the whole card. Its
  // shadow fades in as it finishes (a clipped card can't show one).
  if (!still() && card.classList.contains("menu")) {
    card.classList.add("morph");
    const c = card.getBoundingClientRect(), tall = Math.min(c.height, r.height);
    const l = Math.max(0, r.left - c.left), rt = Math.max(0, c.right - r.right), rest = Math.max(0, c.height - tall);
    const grow = card.animate([{ clipPath: `inset(${up ? rest : 0}px ${rt}px ${up ? 0 : rest}px ${l}px round 10px)` }, { clipPath: "inset(0px 0px 0px 0px round 14px)" }],
      { duration: 300, easing: IOS_EASE });
    grow.onfinish = () => card.classList.add("grown");
    // The choices come in as it opens out, rather than showing cut off at its growing edge.
    for (const k of card.children) {
      k.animate([{ opacity: 0, transform: `translateY(${up ? 4 : -4}px)` }, { opacity: 1, transform: "none" }],
        { duration: 220, delay: 90, easing: "ease-out", fill: "backwards" });
    }
  }
  btn.setAttribute("aria-expanded", "true");
  let open = true;
  const close = (how) => {
    if (!open) return;
    open = false;
    btn.setAttribute("aria-expanded", "false");
    document.removeEventListener("pointerdown", outside, true);
    removeEventListener("scroll", scrolled, true);
    removeEventListener("resize", away);
    removeEventListener("blur", away);
    if (how !== "away" && btn.isConnected) btn.focus({ preventScroll: true });
    done(how);
    if (reduceMotion.matches) return card.remove();
    card.classList.add("closing");
    setTimeout(() => card.remove(), CLOSE);
  };
  const outside = (e) => { if (!card.contains(e.target) && !btn.contains(e.target)) close("away"); };
  const scrolled = (e) => { if (!card.contains(e.target)) close("away"); };
  const away = () => close("away");
  document.addEventListener("pointerdown", outside, true);
  addEventListener("scroll", scrolled, true);
  addEventListener("resize", away);
  addEventListener("blur", away);
  card.addEventListener("focusout", (e) => { if (e.relatedTarget && !card.contains(e.relatedTarget) && e.relatedTarget !== btn) close("away"); });
  // Escape closes the card, not the form it's over.
  card.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close("escape"); } });
  return close;
}

/**
 * A choice from a list (year of birth, an app's rule, the theme): a pill that opens a menu of the choices with a
 * tick by the chosen one, as the apps' pull-down menus do. options are [value, words] pairs; onPick(value) runs
 * when a different one is picked. Arrows, Home, End and Enter work too.
 */
function picker(options, value, onPick, { placeholder, name, start } = {}) {
  let current = value, shut = null;
  // An option can have shorter words for the pill than in the menu: [value, words, pill words].
  const wordsFor = (v) => { const o = options.find(([x]) => x === v); return o && (o[2] ?? o[1]); };
  const btn = pill(wordsFor(current) ?? placeholder ?? "", "listbox");
  if (current == null && placeholder) btn.classList.add("placeholder");
  const label = () => { if (name) btn.setAttribute("aria-label", current == null ? name : `${name}, ${wordsFor(current)}`); };
  label();
  btn.addEventListener("click", () => (shut ? shut("away") : open()));
  btn.addEventListener("keydown", (e) => { if (!shut && (e.key === "ArrowDown" || e.key === "ArrowUp")) { e.preventDefault(); open(); } });

  function open() {
    shut = listMenu(btn, { options, current, start, name, label: btn.getAttribute("aria-labelledby") || btn.firstChild.id, pick, done: () => { shut = null; } });
  }
  function pick(v) {
    shut("pick");
    if (v === current) return;
    current = v;
    btn.say(wordsFor(v));
    btn.classList.remove("placeholder");
    label();
    onPick(v);
  }
  return btn;
}

/**
 * The menu a picker opens out of its button: the choices ([value, words] pairs) with a tick by the chosen one, and
 * after(value), if given, at each one's far end (a child's picture). Arrows, Page Up and Down, Home, End and Enter
 * work. pick(value) runs when one is chosen (it closes the menu); done() as it closes. Returns what closes it.
 */
function listMenu(btn, { options, current, start, name, label, after, pick, done }) {
  let active = Math.max(0, options.findIndex(([x]) => x === (current ?? start)));
  const items = options.map(([v, text], k) => h("div", { role: "option", id: newId(), "aria-selected": String(v === current),
    onclick: () => pick(v), onpointermove: () => activate(k) }, glyph("check", 16, 2.6), h("span", {}, text), after ? after(v) : null));
  const menu = h("div", { class: "menu" + (after ? " with-after" : ""), role: "listbox", tabindex: -1, ...(name ? { "aria-label": name } : { "aria-labelledby": label }),
    onkeydown: (e) => {
      const step = { ArrowDown: 1, ArrowUp: -1, PageDown: 8, PageUp: -8 }[e.key];
      if (step) activate(active + step);
      else if (e.key === "Home") activate(0);
      else if (e.key === "End") activate(items.length - 1);
      else if (e.key === "Enter" || e.key === " ") return e.preventDefault(), pick(options[active][0]);
      else return;
      e.preventDefault();
      items[active].scrollIntoView({ block: "nearest" });
    } }, items);
  function activate(i) {
    active = Math.max(0, Math.min(items.length - 1, i));
    items.forEach((el, k) => el.classList.toggle("active", k === active));
    menu.setAttribute("aria-activedescendant", items[active].id);
  }
  menu.style.minWidth = `${Math.max(btn.offsetWidth, 168)}px`;
  const shut = popover(btn, menu, done);
  activate(active);
  items[active].scrollIntoView({ block: "center" });
  menu.focus({ preventScroll: true });
  return shut;
}

/**
 * Whose alerts are shown: one round picture (the child chosen, or a sign for all of them) that opens a menu out of
 * itself with everyone in it, each name with their picture beside it and a tick by the one shown. onPick(id or null).
 */
function whoPicker(kids, current, onPick) {
  let shut = null;
  const chosen = kids.find((k) => k.id === current) ?? null;
  const face = (k, size) => (k ? avatar(k, size)
    : h("div", { class: "avatar everyone", style: `width:${size}px;height:${size}px` }, glyph("users", Math.round(size * 0.5), 2.2)));
  const btn = h("button", { type: "button", class: "who-pick" + (chosen ? " on" : ""), "aria-haspopup": "listbox", "aria-expanded": "false",
    "aria-label": `Alerts for ${chosen ? chosen.name : "all children"}`, title: chosen ? chosen.name : "All Children" }, face(chosen, 36));
  const byId = new Map(kids.map((k) => [k.id, k]));
  const pick = (id) => {
    shut?.("pick");
    if (id !== (chosen?.id ?? "")) onPick(id || null);
  };
  btn.addEventListener("click", () => (shut ? shut("away")
    : (shut = listMenu(btn, { options: [["", "All Children"], ...kids.map((k) => [k.id, k.name])], current: chosen?.id ?? "", name: "Alerts for",
      after: (id) => face(byId.get(id) ?? null, 28), pick, done: () => { shut = null; } }))));
  btn.addEventListener("keydown", (e) => { if (!shut && (e.key === "ArrowDown" || e.key === "ArrowUp")) { e.preventDefault(); btn.click(); } });
  return btn;
}

/**
 * A child's date of birth: pills for the day, the month and the year, in the order this device writes dates, and
 * a button that clears them. value is "YYYY-MM-DD" or null. The element's read() gives the date, null if none was
 * chosen, or throws if only some of it was.
 */
function birthPicker(value) {
  let [y, m, d] = value ? value.split("-").map(Number) : [null, null, null];
  const thisYear = new Date().getFullYear();
  const days = () => (m ? new Date(y ?? 2000, m, 0).getDate() : 31); // no year yet: 29 February is allowed
  const monthName = (k, month = "long") => new Date(2000, k - 1, 1).toLocaleDateString(undefined, { month });
  const years = Array.from({ length: 17 }, (_, i) => thisYear - 2 - i);
  if (y && !years.includes(y)) years.push(y), years.sort((a, b) => b - a);
  let day, month, year;
  const build = () => {
    day = picker(Array.from({ length: days() }, (_, i) => [i + 1, String(i + 1)]), d, (v) => { d = v; changed(); }, { placeholder: "Day", name: "Day of birth" });
    month = picker(Array.from({ length: 12 }, (_, i) => [i + 1, monthName(i + 1), monthName(i + 1, "short")]), m, (v) => { m = v; fit(); changed(); }, { placeholder: "Month", name: "Month of birth" });
    year = picker(years.map((v) => [v, String(v)]), y, (v) => { y = v; fit(); changed(); }, { placeholder: "Year", name: "Year of birth", start: thisYear - 10 });
  };
  // A shorter month (or February outside a leap year) can't keep the 31st: the day comes down to its last.
  const fit = () => {
    if (d && d > days()) d = days();
    const old = day;
    day = picker(Array.from({ length: days() }, (_, i) => [i + 1, String(i + 1)]), d, (v) => { d = v; changed(); }, { placeholder: "Day", name: "Day of birth" });
    old.replaceWith(day);
  };
  const clear = h("button", { type: "button", class: "picker clear", "aria-label": "Clear date of birth", onclick: () => {
    y = m = d = null;
    const [a, b, c] = [day, month, year];
    build();
    a.replaceWith(day); b.replaceWith(month); c.replaceWith(year);
    changed();
    month.focus();
  } }, glyph("x", 14, 2.4));
  const changed = () => { clear.hidden = !(y || m || d); };
  build();
  const order = new Intl.DateTimeFormat(undefined, { day: "numeric", month: "long", year: "numeric" }).formatToParts(new Date(2000, 10, 30))
    .map((p) => p.type).filter((t) => t === "day" || t === "month" || t === "year");
  const el = h("div", { class: "date-pills", role: "group", "aria-label": "Date of birth" }, order.map((t) => ({ day, month, year })[t]), clear);
  changed();
  el.read = () => {
    if (!y && !m && !d) return null;
    if (!(y && m && d)) throw new Error("Choose the day, month and year they were born, or clear the date.");
    return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
  };
  return el;
}

/** A row for a date of birth: its words, and the pills beside them (under them, on a narrow screen). */
const dateRow = (pills) => { const r = row(h("div", { class: "grow" }, "Date of birth"), pills); r.classList.add("date"); return r; };

/** A child's age in years, from their date of birth (or only the year, which older apps gave). */
function ageOf(c) {
  if (c.birthDate) {
    const [y, m, d] = c.birthDate.split("-").map(Number), t = new Date();
    return t.getFullYear() - y - (t.getMonth() + 1 < m || (t.getMonth() + 1 === m && t.getDate() < d) ? 1 : 0);
  }
  return c.birthYear ? new Date().getFullYear() - c.birthYear : null;
}

/**
 * A choice of time: a pill that opens a ruler you drag, flick, scroll or tap along, like the timer in iOS's Control
 * Centre. A tick for each step, numbers over some of them, the ticks up to the pointer lit, and the time chosen
 * shown large beside the button. values are the steps in order (minutes, or times like "21:00"); say(v) puts one
 * in words; mark(v) is the number over its tick, or null.
 *   Done (or Enter) sets it, and so does clicking elsewhere after moving it; Escape leaves it as it was.
 *   With `none` (words such as "No limit") there's a button for having no value, which the pill then says.
 *   With `action` (such as "Give Time") it's something to do rather than a setting: only that button does it,
 *   and the pill keeps saying "Choose…".
 */
function ruler(values, value, onPick, { say, mark, none, action, start, gap = 10 }) {
  let current = value, shut = null;
  const btn = pill(value == null ? none ?? "Choose…" : say(value), "dialog");
  if (value == null && !none) btn.classList.add("placeholder");
  btn.addEventListener("click", () => (shut ? shut("away") : open()));
  btn.addEventListener("keydown", (e) => { if (!shut && (e.key === "ArrowDown" || e.key === "ArrowUp")) { e.preventDefault(); open(); } });

  function open() {
    const last = values.length - 1;
    const from = Math.max(0, values.indexOf(current ?? start));
    const marked = values.map((v, i) => (mark(v) == null ? -1 : i)).filter((i) => i >= 0);
    const every = marked.length > 1 ? marked[1] - marked[0] : 4; // Page Up and Page Down jump a number at a time
    let pos = from, target = from, lit = -1, raf = 0, drag = null, wheelEnd = 0;

    const ticks = values.map((_, i) => h("i", { style: `left:${i * gap}px` }));
    const track = h("div", { class: "track" }, values.map((v, i) => (mark(v) == null ? null : h("b", { style: `left:${i * gap}px` }, mark(v)))), ticks);
    const scale = h("div", { class: "scale", role: "slider", tabindex: 0, "aria-valuemin": 0, "aria-valuemax": last,
      "aria-labelledby": btn.getAttribute("aria-labelledby") || btn.firstChild.id }, track, h("div", { class: "pointer" }));
    const shown = h("div", { class: "shown", "aria-hidden": "true" });
    const set = h("button", { type: "button", class: "btn small", onclick: () => shut("set") }, action || "Done");
    const cancel = h("button", { type: "button", class: "btn small secondary", onclick: () => shut("escape") }, "Cancel");
    const card = h("div", { class: "ruler", role: "dialog", "aria-labelledby": scale.getAttribute("aria-labelledby") },
      scale, h("div", { class: "foot" }, shown, h("div", { class: "buttons" }, cancel,
        none ? h("button", { type: "button", class: "btn small secondary", onclick: () => shut("none") }, none) : null, set)));

    const clamp = (i) => Math.max(0, Math.min(last, i));
    let width = 0;
    function draw() {
      track.style.transform = `translateX(${width / 2 - pos * gap}px)`;
      const i = clamp(Math.round(pos));
      if (i === lit) return;
      // Light the ticks up to the pointer: only the ones between the old place and the new one change.
      const [lo, hi] = lit < 0 ? [0, last] : [Math.min(i, lit), Math.max(i, lit)];
      for (let k = lo; k <= hi; k++) ticks[k].classList.toggle("on", k <= i);
      lit = i;
      shown.textContent = say(values[i]);
      scale.setAttribute("aria-valuenow", i);
      scale.setAttribute("aria-valuetext", say(values[i]));
    }
    // Glides to a tick, slowing as it arrives (a flick travels further, the same way).
    function go(i) {
      target = clamp(Math.round(i));
      cancelAnimationFrame(raf);
      if (reduceMotion.matches) { pos = target; return draw(); }
      let then = performance.now();
      const step = (now) => {
        const dt = Math.min(50, now - then);
        then = now;
        pos = target + (pos - target) * Math.exp(-dt / 80);
        if (Math.abs(pos - target) < 0.003) pos = target;
        draw();
        if (pos !== target) raf = requestAnimationFrame(step);
      };
      raf = requestAnimationFrame(step);
    }

    scale.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      cancelAnimationFrame(raf);
      try { scale.setPointerCapture(e.pointerId); } catch {} // keeps the drag going outside the card
      drag = { x: e.clientX, pos, travel: 0, moves: [[e.timeStamp, e.clientX]] };
      scale.focus({ preventScroll: true });
    });
    scale.addEventListener("pointermove", (e) => {
      if (!drag) return;
      const dx = e.clientX - drag.x;
      drag.travel = Math.max(drag.travel, Math.abs(dx));
      const p = drag.pos - dx / gap;
      pos = p < 0 ? p * 0.35 : p > last ? last + (p - last) * 0.35 : p; // it gives a little past either end
      drag.moves.push([e.timeStamp, e.clientX]);
      if (drag.moves.length > 5) drag.moves.shift();
      draw();
    });
    const release = (e) => {
      if (!drag) return;
      const d = drag;
      drag = null;
      if (e.type === "pointercancel") return go(pos);
      if (d.travel < 4) { // a tap: to the tick tapped
        const r = scale.getBoundingClientRect();
        return go(pos + (e.clientX - r.left - r.width / 2) / gap);
      }
      const [t0, x0] = d.moves[0], [t1, x1] = d.moves.at(-1);
      const speed = t1 > t0 && e.timeStamp - t1 < 90 ? -(x1 - x0) / (t1 - t0) / gap : 0; // ticks a millisecond
      go(pos + speed * 240);
    };
    scale.addEventListener("pointerup", release);
    scale.addEventListener("pointercancel", release);
    scale.addEventListener("wheel", (e) => {
      e.preventDefault();
      const d = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
      if (e.deltaMode || (Math.abs(d) >= 50 && Number.isInteger(d))) return go(target + Math.sign(d)); // a mouse wheel: a tick a notch
      cancelAnimationFrame(raf); // a trackpad: follows the fingers, then settles on a tick
      pos = clamp(pos + d / gap);
      draw();
      clearTimeout(wheelEnd);
      wheelEnd = setTimeout(() => go(pos), 90);
    }, { passive: false });
    scale.addEventListener("keydown", (e) => {
      const by = { ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1, PageUp: every, PageDown: -every }[e.key];
      if (by) go(target + by);
      else if (e.key === "Home") go(0);
      else if (e.key === "End") go(last);
      else if (e.key === "Enter") shut("set");
      else return;
      e.preventDefault();
    });

    shut = popover(btn, card, (how) => {
      shut = null;
      cancelAnimationFrame(raf);
      clearTimeout(wheelEnd);
      const v = values[clamp(Math.round(drag ? pos : target))];
      if (how === "none") {
        if (current != null) { current = null; btn.say(none); onPick(null); }
      } else if (how === "set" || (how === "away" && !action && clamp(Math.round(target)) !== from)) {
        if (action) return onPick(v);
        if (v === current) return;
        current = v;
        btn.say(say(v));
        btn.classList.remove("placeholder");
        onPick(v);
      }
    });
    width = scale.clientWidth;
    draw();
    scale.focus({ preventScroll: true });
  }
  return btn;
}

/** Minutes for a ruler's numbers: 30m, 1h, 1h30. */
const short = (m) => (m < 60 ? `${m}m` : m % 60 ? `${Math.floor(m / 60)}h${m % 60}` : `${m / 60}h`);
/** Steps of minutes from `from` to `to`, with the one already chosen kept if it falls between. */
const steps = (from, to, by, keep) => [...new Set([...Array.from({ length: (to - from) / by + 1 }, (_, k) => from + k * by), ...(keep == null ? [] : [keep])])].sort((x, y) => x - y);
/** A time of day ("21:00") as the device shows times: 9:00 PM, or 21:00. */
const clock = (hm) => { const [hh, mm] = hm.split(":").map(Number); return new Date(2000, 0, 1, hh, mm).toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" }); };
/** A time on the hour as a ruler's number: 9 PM, or 21. */
const hour = (hm) => (hm.endsWith(":00") ? new Date(2000, 0, 1, Number(hm.slice(0, 2))).toLocaleTimeString(undefined, { hour: "numeric" }) : null);
/** Times every 15 minutes through the day, with the one already chosen kept if it falls between. */
function times(keep) {
  const list = Array.from({ length: 96 }, (_, k) => `${String(Math.floor(k / 4)).padStart(2, "0")}:${String((k % 4) * 15).padStart(2, "0")}`);
  if (keep && !list.includes(keep)) list.push(keep), list.sort();
  return list;
}
const errorBox = () => h("div", { class: "error", hidden: true, role: "alert" });
/** Says what went wrong under a form, and shakes the form's fields, as a head shakes no. */
function showError(box, e) {
  const text = e.message || String(e), was = !box.hidden;
  if (was && box.textContent === text) return shake(box.closest("form")?.querySelector(".list") || box);
  box.textContent = text;
  box.hidden = false;
  shake(box.closest("form")?.querySelector(".list") || box);
  if (still()) return;
  if (was) return box.animate([{ opacity: 0.2 }, { opacity: 1 }], { duration: 200, easing: "ease-out" });
  // Opening out from nothing: its height grows, so what's under it slides down rather than jumping.
  const height = box.offsetHeight, cs = getComputedStyle(box);
  box.animate([{ height: "0px", marginTop: "0px", marginBottom: "0px", opacity: 0, transform: "translateY(-4px)" },
    { height: `${height}px`, marginTop: cs.marginTop, marginBottom: cs.marginBottom, opacity: 1, transform: "none" }],
    { duration: 260, easing: IOS_EASE });
}

// ---- small movements: what's changed, shown gently. Each one stands still with Reduce Motion. ----------------

const still = () => reduceMotion.matches || !document.body.animate;

function shake(el) {
  if (!el || still()) return;
  el.animate([{ transform: "none" }, { transform: "translateX(-8px)" }, { transform: "translateX(7px)" }, { transform: "translateX(-5px)" },
    { transform: "translateX(3px)" }, { transform: "none" }], { duration: 420, easing: "ease-out" });
}

/** Changes an element's words by lifting the old ones out and the new ones up in their place ("Play Sound" to "Sent"). */
function swapText(el, text) {
  if ((el.swapTo ?? el.textContent) === text) return;
  el.swapTo = text;
  if (still()) { el.textContent = text; el.swapTo = undefined; return; }
  const out = el.animate([{ opacity: 1, transform: "none", filter: "blur(0)" }, { opacity: 0, transform: "translateY(-35%)", filter: "blur(2px)" }],
    { duration: 120, easing: "ease-in", fill: "forwards" });
  out.onfinish = () => {
    if (el.swapTo !== text) return; // changed again meanwhile: the later change finishes it
    el.textContent = text;
    el.swapTo = undefined;
    out.cancel();
    el.animate([{ opacity: 0, transform: "translateY(35%)", filter: "blur(2px)" }, { opacity: 1, transform: "none", filter: "blur(0)" }],
      { duration: 260, easing: "cubic-bezier(.2, .8, .2, 1)" });
  };
}

/** Changes an icon: the new one springs in where the old one was. */
function swapIcon(holder, name, size = 18, stroke = 2.2) {
  const next = glyph(name, size, stroke);
  const old = holder.querySelector("svg");
  if (old) old.replaceWith(next); else holder.append(next);
  if (!still()) next.animate([{ opacity: 0, transform: "scale(.4) rotate(-40deg)", filter: "blur(3px)" }, { opacity: 1, transform: "none", filter: "blur(0)" }],
    { duration: 360, easing: "cubic-bezier(.34, 1.56, .64, 1)" });
}

/** Counts a number up from 0 to its value, quickly at first and settling as it arrives. */
function countUp(el, to, format) {
  el.removeAttribute("data-count");
  if (still() || !(to > 0)) return;
  const start = performance.now(), ms = 900;
  const step = (now) => {
    if (!el.isConnected) return;
    const t = Math.min(1, (now - start) / ms);
    el.textContent = format(Math.round(to * (1 - Math.pow(1 - t, 4))));
    if (t < 1) requestAnimationFrame(step);
  };
  el.textContent = format(0);
  requestAnimationFrame(step);
}

/** What each marked number last showed, to tell which ones have changed when the page is drawn again. */
const shownNumbers = new Map();
/**
 * A number that's changed in front of you ("1 hr 5 min" to "1 hr 6 min"): each digit that's different turns over like
 * a drum, the old one rolling up and away and the new one coming up from below with a small bounce. Matched from the
 * right, where numbers change.
 */
function rollDigits(el, was) {
  if (still()) return;
  const now = el.textContent;
  const shift = now.length - was.length; // lined up from the right: "9 min" and "10 min" end the same way
  el.replaceChildren(...[...now].map((ch, i) => {
    const old = was[i - shift];
    if (!/\d/.test(ch) || old === ch) return ch;
    const box = h("span", { class: "roll" }, h("span", { class: "roll-new" }, ch));
    if (old && /\d/.test(old)) box.prepend(h("span", { class: "roll-old", "aria-hidden": "true" }, old));
    return box;
  }));
  el.querySelectorAll(".roll-old").forEach((o) => o.animate([{ transform: "none", opacity: 1, filter: "blur(0)" },
    { transform: "translateY(-60%) rotateX(70deg)", opacity: 0, filter: "blur(2px)" }], { duration: 220, easing: "ease-in", fill: "forwards" }));
  el.querySelectorAll(".roll-new").forEach((n, k) => n.animate([{ transform: "translateY(60%) rotateX(-70deg)", opacity: 0, filter: "blur(2px)" },
    { transform: "none", opacity: 1, filter: "blur(0)" }], { duration: 460, delay: 40 * k, easing: "cubic-bezier(.34, 1.56, .64, 1)", fill: "backwards" }));
  setTimeout(() => { if (el.isConnected) el.textContent = now; }, 700); // plain words again once it's settled
}

/** Empties a text box by letting what's typed blur and drift apart, as after a wrong password. */
function dissolveClear(input) {
  if (!input.value) return;
  if (still()) { input.value = ""; return; }
  const a = input.animate([{ opacity: 1, filter: "blur(0)", letterSpacing: "0px" }, { opacity: 0, filter: "blur(5px)", letterSpacing: "6px" }],
    { duration: 300, easing: "ease-in", fill: "forwards" });
  a.onfinish = () => { input.value = ""; a.cancel(); input.focus(); };
}

/** A tick drawn in a circle, for something that's just been done (a phone linked). */
function successCheck(size = 64) {
  const svg = document.createElementNS(SVG, "svg");
  for (const [k, v] of Object.entries({ viewBox: "0 0 52 52", width: size, height: size, "aria-hidden": "true" })) svg.setAttribute(k, v);
  svg.innerHTML = '<circle cx="26" cy="26" r="24" pathLength="1"/><path d="M15 27.5l7 7 15-15" pathLength="1"/>';
  return h("div", { class: "success" }, svg);
}

/**
 * A short message at the bottom of the screen, after something's done (a request answered, a phone locked):
 * it rises in, and goes by itself after a few seconds. Screen readers read it out.
 */
let toasts = null, toastNow = null;
function toast(message, iconName = "check") {
  if (!toasts) { toasts = h("div", { class: "toasts", "aria-live": "polite" }); document.body.append(toasts); }
  toastNow?.();
  const el = h("div", { class: "toast" }, glyph(iconName, 18, 2.4), h("span", {}, message));
  toasts.append(el);
  let timer = 0;
  const go = () => {
    clearTimeout(timer);
    if (toastNow === go) toastNow = null;
    if (still()) return el.remove();
    el.classList.add("closing");
    setTimeout(() => el.remove(), CLOSE);
  };
  toastNow = go;
  timer = setTimeout(go, 3500);
}

/** One grey shape; [i] staggers the light passing over it. */
const bone = (cls, i, w) => h("i", { class: "bone" + (cls ? " " + cls : ""), style: `--i:${i}` + (w ? `;width:${w}%` : "") });
/**
 * A word-shaped grey bar, [w] pixels wide, sitting on a line of text. Put in a box with the real words' class
 * (greyLine), the line is the real line's height, so what loads takes exactly the room its grey shape took.
 */
const word = (w, i) => h("i", { class: "bone text", style: `--i:${i};width:${w}px` });
const greyLine = (cls, w, i) => h("div", { class: cls || null }, word(w, i));
/**
 * Grey shapes where a list's rows will be, a soft light passing down them while they load, each built like the
 * rows that come: [lead] is "tile" (a row's icon), "activity" (an app's small icon, then a time on the right),
 * "alert" (an app's icon with the child on its corner, then three lines) or "none".
 */
function bones(rows = 3, from = 0, lead = "tile") {
  return h("div", { class: "list" }, Array.from({ length: rows }, (_, r) => {
    const i = from + r * 2;
    if (lead === "alert") {
      return h("div", { class: "row icon alert-row" }, h("div", { class: "bone-mark" }, bone("app", i), bone("round small", i)),
        h("div", { class: "grow" }, h("div", { class: "alert-top" }, h("strong", {}, word(96 - r * 14, i))),
          greyLine("sub", 150 + (r % 2) * 30, i + 1), greyLine("clamp preview", 190 - (r % 3) * 24, i + 1)));
    }
    const first = lead === "tile" ? bone("tile", i) : lead === "activity" ? bone("tile small", i) : null;
    return h("div", { class: "row" + (first ? " icon" : "") }, first,
      h("div", { class: "grow" }, greyLine(lead === "activity" ? "clip" : "", 150 - (r % 3) * 22, i), greyLine("sub", 96 + (r % 2) * 28, i + 1)),
      lead === "activity" ? h("span", { class: "notice" }, word(38, i + 1)) : null);
  }));
}
/** A section's heading and rows, in grey. */
const boneSection = (rows, from, lead) => h("div", { class: "section" }, greyLine("header", 96, from), bones(rows, from + 1, lead));
/** A grey week of bars, like the real week's: seven bars, each with its day's letter under it. */
const boneWeek = (from, small) => small
  ? h("div", { class: "bone-bars small" }, [40, 64, 30, 80, 52, 70, 46].map((x, j) => h("i", { class: "bone", style: `--i:${from + j};height:${x}%` })))
  : h("div", { class: "bars" }, [44, 70, 52, 86, 60, 30, 76].map((x, j) => h("div", {},
    h("span", { class: "track" }, h("i", { class: "bone bar-bone", style: `--i:${from + j};height:${x}%` })), h("small", {}, word(8, from + j)))));
/** A child's card in grey, built like the real one: picture, name and phones, then today's time and the week. */
const boneChildCard = (i) => h("div", { class: "child-card" },
  h("div", { class: "head" }, bone("round", i), h("div", { class: "grow" }, greyLine("name", 70, i), greyLine("sub", 132, i + 1))),
  h("div", { class: "foot" }, h("div", {}, greyLine("num", 72, i + 1), greyLine("sub", 40, i + 2)), boneWeek(i + 2, true)));
/**
 * A child's page while it loads, in its own shape, from what the family list already says about them ([c]): their
 * picture, name and age as they are, screen time (with its week if they have some), their phones with each one's
 * buttons, then limits.
 */
const skeletonPage = (c) => {
  const devices = c?.devices || [];
  const days = c && weeks[c.id]?.days;
  const chart = days ? days.some((x) => x.minutes > 0) : devices.length > 0;
  const iconRow = (w, i, sub) => h("div", { class: "row icon" }, bone("tile", i),
    h("div", { class: "grow" }, greyLine("", w, i), sub ? greyLine("sub", sub, i + 1) : null));
  const button = (w, i) => h("i", { class: "bone btn-bone", style: `--i:${i};width:${w}px` });
  return h("div", { class: "skeleton wide-page", role: "status", "aria-label": "Loading" },
    h("div", { class: "hero wide-page" }, h("div", { class: "face-button" }, c ? avatar(c, 84) : h("i", { class: "bone face avatar" })),
      h("div", {}, h("h2", {}, c ? c.name : word(110, 1)), c && ageOf(c) != null ? h("p", {}, `Age ${ageOf(c)}`) : null)),
    h("div", { class: "cols wide-page" },
      h("div", { class: "col" },
        h("div", { class: "section" }, greyLine("header", 84, 2), h("div", { class: "list" },
          h("div", { class: "row", style: "display:block" }, greyLine("notice", 44, 3), greyLine("big", 120, 3), chart ? boneWeek(4) : null),
          h("div", { class: "row" }, h("div", { class: "grow" }, word(150, 11)), h("i", { class: "bone picker-bone", style: "--i:11" })))),
        h("div", { class: "section" }, greyLine("header", 60, 12), h("div", { class: "list" },
          ...devices.map((dev, k) => h("div", { class: "row" }, h("div", { class: "grow" }, greyLine("", 110, 13 + k), greyLine("sub", 180, 13 + k)),
            h("div", { class: "device-actions" }, (dev.platform === "android" ? [81, 103, 70] : dev.platform === "computer" ? [70] : [103, 70]).map((w) => button(w, 13 + k))))),
          iconRow(90, 14), devices.length ? iconRow(100, 15) : null),
          devices.length ? h("div", { class: "footer" }, `${c.name} needs an unlink code from you to unlink their phone.`) : null),
        h("div", { class: "section" }, greyLine("header", 50, 16), h("div", { class: "list" }, iconRow(100, 17)))),
      h("div", { class: "col" },
        h("div", { class: "section" }, greyLine("header", 34, 18), h("div", { class: "list" }, iconRow(110, 19), iconRow(130, 20), iconRow(96, 21))),
        h("div", { class: "section" }, greyLine("header", 62, 22), h("div", { class: "list" }, iconRow(140, 23), iconRow(120, 24), iconRow(104, 25))))));
};
/** The Family page on a phone while it loads: the day's card, a child's card and alerts, in grey. */
const skeletonPhoneFamily = () => h("div", { class: "skeleton", role: "status", "aria-label": "Loading" },
  h("div", { class: "glance" }, [0, 1, 2].map((k) => h("div", { class: "cell" }, h("div", { class: "label" }, h("span", {}, word(k ? 52 : 80, k))), greyLine("num", k ? 22 : 64, k)))),
  h("div", { class: "section" }, greyLine("header", 64, 3), h("div", { class: "cards" }, boneChildCard(4))),
  boneSection(3, 8, "alert"));
/** The Family page on a computer while it loads: the three numbers, the children's cards and the latest alerts, in grey. */
const skeletonDashboard = () => h("div", { class: "skeleton", role: "status", "aria-label": "Loading" },
  h("div", { class: "stats" }, [0, 1, 2].map((k) => h("div", { class: "stat" },
    h("div", { class: "label" }, h("span", {}, word([124, 88, 70][k], k))), greyLine("num", [92, 26, 26][k], k), greyLine("sub", [118, 128, 84][k], k)))),
  h("div", { class: "dash" },
    h("div", { class: "section" }, greyLine("header", 64, 3), h("div", { class: "cards" }, boneChildCard(4), boneChildCard(5))),
    boneSection(5, 8, "alert")));

/** Six numbers, popping up one after another (a code to type on a phone). */
const digits = (code) => h("div", { class: "code digits" }, [...code].map((d, i) => h("span", { style: `--i:${i}`, class: i === 3 ? "gap" : null }, d)));

function nav(title, back, action) {
  return h("div", { class: "nav" },
    back ? h("button", { class: "back", "aria-label": "Back", title: "Back", onclick: () => { move = "pop"; back(); } }, glyph("chevron-left", 22, 2.4)) : null,
    h("div", { class: "spacer" }), action || null);
}

// ---- signing in --------------------------------------------------------------------------------

function signOut() {
  if (state.token) fetch("/v1/auth/signout", { method: "POST", headers: { Authorization: "Bearer " + state.token } }).catch(() => {});
  localStorage.removeItem("rethink.token");
  for (const u of photoReady.values()) URL.revokeObjectURL(u);
  photoReady.clear();
  photoLoading.clear();
  childCache.clear(); // nothing of this family's is kept for whoever signs in next
  shownNumbers.clear();
  overviewCounted = false;
  localStorage.removeItem("rethink.familyName");
  clearTimeout(mapView?.timer);
  mapView?.live?.destroy();
  mapView = null;
  document.querySelector(".map-shelf")?.remove();
  Object.assign(state, { token: null, family: null, alerts: [], requests: [], view: null, tab: "family" });
  render();
}

function signedIn(token) {
  state.token = token;
  localStorage.setItem("rethink.token", token);
  refresh();
}

/**
 * Signing in, creating an account, and a forgotten password: "signup" emails a code, then "verify" takes it and
 * makes the account (`account` is what was typed on "signup"); "forgot" asks for the email and sends a code to it,
 * then "code" takes that code and a new password.
 */
function authPage(mode = "signin", sentTo = "", account = null, problem = "") {
  move = null; // the sign-in and create-account pages open still, with no movement
  const err = errorBox();
  const newPassword = mode === "signup" || mode === "code";
  const name = h("input", { type: "text", placeholder: "Name", autocomplete: "name", value: account?.name ?? "" });
  const email = h("input", { type: "email", placeholder: "Email", autocomplete: "username", value: sentTo });
  const password = h("input", { type: "password", placeholder: mode === "code" ? "New password (8 or more characters)" : newPassword ? "Password (8 or more characters)" : "Password", autocomplete: newPassword ? "new-password" : "current-password" });
  const code = h("input", { type: "text", placeholder: "6-digit code", inputmode: "numeric", autocomplete: "one-time-code", maxlength: "7" });
  const submit = h("button", { class: "btn", type: "submit" }, { signup: "Continue", verify: "Create Account", forgot: "Send Code", code: "Reset Password" }[mode] ?? "Sign In");
  if (mode === "signup" && account) password.value = account.password;
  // Agreeing to the terms: a box that has to be ticked before an account can be made.
  const agree = h("input", { type: "checkbox", id: "agree", checked: !!account?.acceptTerms, // named by its label's words, "I'm 18 or over…" included
    onchange: () => { submit.disabled = !agree.checked; if (withGoogle) withGoogle.disabled = !agree.checked; } });
  // Sign in with Google, once it's set up on the server. A new account with it needs the box ticked too.
  const withGoogle = mode === "signin" || mode === "signup"
    ? h("button", { class: "btn google", type: "button", onclick: () => google(mode, mode === "signup" && agree.checked) }, googleMark(), "Continue with Google") : null;
  const googleBox = withGoogle ? h("div", { class: "google-box", hidden: googleOn !== true }, withGoogle) : null;
  if (googleBox) googleKnown.then(() => { googleBox.hidden = !googleOn; });
  if (mode === "signup") submit.disabled = withGoogle.disabled = !agree.checked;
  const form = h("form", {
    onsubmit: async (e) => {
      e.preventDefault();
      submit.disabled = true;
      try {
        if (mode === "signup") {
          const typed = { name: name.value, email: email.value.trim(), password: password.value, acceptTerms: agree.checked };
          await api("POST", "/v1/auth/signup/code", typed);
          move = "push";
          authPage("verify", typed.email, typed);
        } else if (mode === "verify") {
          const r = await api("POST", "/v1/auth/signup", { ...account, code: code.value, deviceName: "Web browser" });
          await leaveAuth();
          signedIn(r.token);
        } else if (mode === "forgot") {
          await api("POST", "/v1/auth/reset", { email: email.value });
          move = "push";
          authPage("code", email.value.trim());
        } else if (mode === "code") {
          const r = await api("POST", "/v1/auth/reset/confirm", { email: sentTo, code: code.value, newPassword: password.value });
          await leaveAuth();
          signedIn(r.token);
        } else {
          const r = await api("POST", "/v1/auth/signin", { email: email.value, password: password.value, deviceName: "Web browser" });
          await leaveAuth();
          signedIn(r.token);
        }
      } catch (e2) {
        showError(err, e2);
        submit.disabled = false;
        if (mode === "signin") dissolveClear(password); // a wrong password goes, ready to type again
      }
    },
  },
  section(null, (mode === "code" ? [row(code), row(password)] : mode === "verify" ? [row(code)] : mode === "forgot" ? [row(email)]
    : [mode === "signup" ? row(name) : null, row(email), row(password),
      mode === "signup" ? h("label", { class: "row agree", for: "agree" }, agree, h("span", { class: "grow" }, "I'm 18 or over and agree to the ",
        h("a", { href: "/terms.html", target: "_blank", rel: "noopener" }, "Terms of Service"), " and ",
        h("a", { href: "/privacy.html", target: "_blank", rel: "noopener" }, "Privacy Policy"), ".")) : null]).filter(Boolean)),
  err, submit, googleBox);
  show(h("div", { class: "center-page" },
    logo(),
    h("h1", { class: "large", style: "text-align:center" }, mode === "signup" ? "Create Account" : mode === "verify" ? "Check Your Email" : mode === "forgot" || mode === "code" ? "Reset Password" : "ReThink"),
    h("p", { class: "subtitle", style: "text-align:center;margin-top:-6px" },
      mode === "forgot" ? "Enter your account's email, and we'll send you a code to reset your password."
        : mode === "code" ? `Enter the code we emailed to ${sentTo} and a new password.`
          : mode === "verify" ? `Enter the 6-digit code we emailed to ${sentTo}. It works for 15 minutes.`
            : "Keeping parents updated and kids safer online."),
    form,
    h("div", { style: "text-align:center;margin-top:20px;display:grid;gap:10px" },
      mode !== "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("signin"); } }, "Sign In Instead") : null,
      mode !== "signup" && mode !== "verify" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("signup"); } }, "Create an Account") : null,
      mode === "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("forgot"); } }, "Forgot Password?") : null,
      mode === "code" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("forgot", sentTo); } }, "Send a new code") : null,
      mode === "verify" ? h("a", { href: "#", onclick: async (e) => {
        e.preventDefault();
        try {
          await api("POST", "/v1/auth/signup/code", account);
          $app.querySelector(".center-page .subtitle").textContent = `We emailed a new code to ${sentTo}. It works for 15 minutes.`;
          code.value = "";
          code.focus();
        } catch (e2) { showError(err, e2); }
      } }, "Send a new code") : null,
      mode === "verify" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); authPage("signup", sentTo, account); } }, "Use a different email") : null)));
  (mode === "signup" ? name : mode === "code" || mode === "verify" ? code : email).focus({ preventScroll: true });
  if (problem) { err.textContent = problem; err.hidden = false; }
}

// ---- Sign in with Google -------------------------------------------------------------------------
// The page goes to Google through the server, and comes back with a one-time code, which is swapped for a sign-in
// with a secret kept in this tab only, so the code is no use to anything else that sees it.

/** Whether the server has Sign in with Google set up (null until it's known). */
// Whether Sign in with Google is set up: as it was last time at first (so its button is there from the start rather
// than popping in), then as the server says.
let googleOn = { "1": true, "0": false }[localStorage.getItem("rethink.google")] ?? null;
const googleKnown = fetch("/v1/auth/options").then((r) => r.json())
  .then((o) => { googleOn = !!o.google; localStorage.setItem("rethink.google", googleOn ? "1" : "0"); })
  .catch(() => { googleOn = googleOn ?? false; });
const b64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function google(mode, terms) {
  const random = (n) => b64url(crypto.getRandomValues(new Uint8Array(n)));
  const started = { state: random(24), verifier: random(32), mode };
  const challenge = b64url(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(started.verifier))));
  sessionStorage.setItem("rethink.google", JSON.stringify(started));
  const q = new URLSearchParams({ state: started.state, challenge, ...(terms ? { terms: "1" } : {}) });
  // In the computer app, Google is opened in the computer's browser (Google doesn't sign in inside apps); the app
  // brings the answer back here.
  location.href = window.RETHINK_DESKTOP?.google ? `/desktop/google?${q}` : `/v1/auth/google/start?app=web&${q}`;
}

/** Back from Google (#google&code=... or &error=...): signed in, or the sign-in page saying what happened. */
async function backFromGoogle() {
  const answer = new URLSearchParams(location.hash.slice("#google&".length));
  history.replaceState(null, "", location.pathname + location.search);
  let started = null;
  try { started = JSON.parse(sessionStorage.getItem("rethink.google")); } catch { /* none */ }
  sessionStorage.removeItem("rethink.google");
  const mode = started?.mode === "signup" ? "signup" : "signin";
  if (!started || answer.get("state") !== started.state) return authPage(mode, "", null, "That Google sign-in didn't work. Try again.");
  const error = answer.get("error");
  if (error === "terms") return authPage("signup", "", null, "There's no ReThink account for that Google account yet. To make one, tick the box to agree, then choose Continue with Google.");
  if (error) return authPage(mode, "", null, error === "cancelled" ? "" : "Google couldn't confirm your email. Try again, or use your email and password.");
  try {
    const r = await api("POST", "/v1/auth/google/finish", { code: answer.get("code"), verifier: started.verifier, deviceName: "Web browser" });
    move = "reveal";
    signedIn(r.token);
  } catch (e) { authPage(mode, "", null, e.message); }
}

/** Google's "G", as its sign-in buttons must show it. */
function googleMark() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 48 48");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = '<path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>'
    + '<path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>'
    + '<path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>'
    + '<path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>';
  return svg;
}

/** Signed in (or the account made): the sign-in page lifts away and fades before what's next comes in. */
async function leaveAuth() {
  const page = $app.querySelector(".center-page");
  if (!page || still()) return;
  await page.animate([{ opacity: 1, transform: "none" }, { opacity: 0, transform: "translateY(-10px) scale(.985)" }],
    { duration: 260, easing: "cubic-bezier(.4, 0, 1, 1)", fill: "forwards" }).finished.catch(() => {});
  move = "reveal";
}

/** ReThink's logo on its own, in the text colour (black, or white in dark mode), so it sits on the page. */
function logo() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "20 14 70 72");
  svg.innerHTML = '<path fill="currentColor" d="M20 14H60.5A22.5 22.5 0 0 1 69.84 56.97L90 86H70L40.83 44H60.5A7.5 7.5 0 0 0 60.5 29H30.42L20 14ZM20 22.77L40 51.57V86H20Z"/>';
  return h("div", { class: "logo", "aria-hidden": "true" }, svg);
}

// ---- data ----------------------------------------------------------------------------------------

async function refresh({ live = false } = {}) {
  if (!state.token) return render();
  const first = !state.family;
  lastFull = performance.now();
  if (first) setTimeout(warmMap, 0); // while the loading shapes show
  // A live update: what's on the page now, so what's new can arrive with a little movement once it's drawn.
  const before = live && !first ? { alerts: new Set(state.alerts.map((a) => String(a.id))), requests: new Set(state.requests.map((r) => String(r.id))), nums: numbersShown() } : null;
  try {
    const [family, alerts, requests] = await Promise.all([api("GET", "/v1/family"), api("GET", "/v1/alerts?limit=200"), api("GET", "/v1/requests")]);
    Object.assign(state, { family, alerts: alerts.alerts.map(withCategory), requests: requests.requests });
  } catch (e) { state.loadError = e.message; }
  if (state.view) return;
  // A page still arriving (just gone back to, say) isn't drawn again until it's in place, or it would jump there.
  const wait = settled - performance.now();
  if (wait > 0) {
    await new Promise((done) => setTimeout(done, wait));
    if (state.view) return;
  }
  if (first && state.family) {
    move = move || "reveal";
    // Each child's page fetched now, in the background, so it opens straight away when tapped.
    setTimeout(() => { for (const k of state.family?.children ?? []) if (!childCache.has(k.id)) fetchChild(k.id).catch(() => {}); }, 1200);
  }
  render();
  if (before) arrived(before);
}

// ---- live ----------------------------------------------------------------------------------------
// While the website is open and in view, it asks every 4 seconds whether anything changed in the family (a tiny
// answer: GET /v1/family/pulse) and fetches the rest only then, so a new alert, request or minute of screen time
// shows up within seconds, sliding in. Everything is fetched again once a minute too, for changes the pulse doesn't
// cover (another parent reading or deleting an alert).
let pulseSeen = null, lastFull = 0;
async function pulse() {
  if (!state.token || state.view || document.visibilityState !== "visible" || !state.family) return;
  try {
    const { v } = await api("GET", "/v1/family/pulse");
    const changed = pulseSeen !== null && v !== pulseSeen;
    pulseSeen = v;
    if (changed || performance.now() - lastFull > 60_000) await refresh({ live: true });
  } catch { /* offline for a moment: the next pulse tries again */ }
}
setInterval(pulse, 4000);
document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") pulse(); });

/** The numbers on the page now, by where they are: the overview's, each child's minutes. */
function numbersShown() {
  return new Map([...$app.querySelectorAll(".num")].map((el, i) => [numberKey(el, i), el.textContent]));
}
function numberKey(el, i) {
  const box = el.closest(".stat, .cell, .child-card, .section");
  return `${i}|${box?.querySelector(".label, strong, .header")?.textContent ?? ""}`;
}

/** After a live update: new alerts and requests slide in where they now are, and numbers that changed give a little pop. */
function arrived(before) {
  if (still()) return;
  const slide = (el) => el.animate([{ opacity: 0, transform: "translateY(-10px) scale(.98)" }, { opacity: 1, transform: "none" }],
    { duration: 460, easing: "cubic-bezier(.2, .8, .2, 1)" });
  for (const el of $app.querySelectorAll("[data-alert]")) if (!before.alerts.has(el.dataset.alert)) slide(el);
  for (const el of $app.querySelectorAll("[data-request]")) if (!before.requests.has(el.dataset.request)) slide(el);
  [...$app.querySelectorAll(".num")].forEach((el, i) => {
    const was = before.nums.get(numberKey(el, i));
    if (was !== undefined && was !== el.textContent && !el.dataset.key) el.animate([{ transform: "scale(1)" }, { transform: "scale(1.14)", offset: .35 }, { transform: "scale(1)" }],
      { duration: 480, easing: "cubic-bezier(.34, 1.56, .64, 1)" });
  });
}

// ---- pages ---------------------------------------------------------------------------------------

function render() {
  if (!state.token) {
    // The landing page's Create Account opens that form straight away.
    const create = location.hash === "#create";
    if (create) history.replaceState(null, "", location.pathname + location.search);
    return authPage(create ? "signup" : "signin");
  }
  if (state.view) return state.view();
  state.childId = null;
  const page = state.tab === "alerts" ? alertsPage(null) : state.tab === "settings" ? settingsPage() : state.tab === "map" ? mapPage() : familyPage();
  show(page, tabBar());
}

/** The tab bar, made once and kept (see show()). `at` is the tab its pill sits behind. */
let bar = null;
const TABS = ["family", "map", "alerts", "settings"];
/** Where each tab was scrolled to, so going back to a tab finds it as you left it, as on iPhone. */
const scrolls = {};

function tabBar() {
  if (!bar) {
    const tab = (id, name, label) => h("button", { type: "button", onclick: () => goTab(id) }, glyph(name, 22, 1.9), label);
    const lens = h("span", { class: "lens", "aria-hidden": "true" });
    const buttons = [tab("family", "users", "Family"), tab("map", "map", "Map"), tab("alerts", "bell", "Alerts"), tab("settings", "settings", "Settings")];
    bar = { nav: h("nav", { class: "tabs", hidden: true }, lens, ...buttons), lens, buttons, at: -1 };
    document.body.append(bar.nav);
  }
  const now = TABS.indexOf(state.tab), from = bar.at;
  bar.at = now;
  bar.buttons.forEach((b, i) => {
    b.classList.toggle("on", i === now);
    if (i === now) b.setAttribute("aria-current", "page"); else b.removeAttribute("aria-current");
    b.firstChild.setAttribute("stroke-width", i === now ? 2.3 : 1.9);
  });
  // New alerts counted on the Alerts tab, as on a computer's sidebar.
  const unread = unreadCount(), alertsTab = bar.buttons[TABS.indexOf("alerts")];
  let count = alertsTab.querySelector(".tab-count");
  if (unread) {
    if (!count) alertsTab.append(count = h("span", { class: "tab-count", "aria-hidden": "true" }));
    count.textContent = unread > 99 ? "99+" : String(unread);
    alertsTab.setAttribute("aria-label", `Alerts, ${unread} new`);
  } else { count?.remove(); alertsTab.removeAttribute("aria-label"); }
  requestAnimationFrame(() => slideLens(bar.lens, bar.buttons[from], bar.buttons[now]));
  return bar.nav;
}
const unreadCount = () => state.alerts.filter((a) => !a.seen).length;

function goTab(id) {
  if (state.tab === id) return;
  scrolls[state.tab] = window.scrollY;
  state.tab = id;
  move = "tab";
  render();
  window.scrollTo(0, scrolls[id] || 0);
}

/** Puts the pill behind the chosen tab's icon; coming from another tab, it slides over on a gentle spring. */
function slideLens(lens, from, to) {
  if (lens.offsetParent === null) return; // the bar is hidden: placed when it's shown again
  const PILL = 60;
  const at = (b) => b.offsetLeft + (b.offsetWidth - PILL) / 2;
  const x1 = at(to);
  // From where it is now, even halfway through sliding to another tab.
  const now = /matrix\(([^)]+)\)/.exec(getComputedStyle(lens).transform);
  const x0 = !from || from === to ? x1 : now ? parseFloat(now[1].split(",")[4]) : at(from);
  for (const a of lens.getAnimations?.() || []) a.cancel();
  Object.assign(lens.style, { width: PILL + "px", transform: `translateX(${x1}px)` });
  if (Math.abs(x1 - x0) < 1 || reduceMotion.matches || !lens.animate) return;
  const w0 = (2 * Math.PI) / 0.45, z = 0.82, wd = w0 * Math.sqrt(1 - z * z), ms = 600, frames = [];
  for (let i = 0; i <= 36; i++) {
    const t = (i / 36) * (ms / 1000);
    const p = 1 - Math.exp(-z * w0 * t) * (Math.cos(wd * t) + ((z * w0) / wd) * Math.sin(wd * t));
    const stretch = 1 + 0.25 * Math.sin(Math.PI * Math.min(t / 0.3, 1)); // a little longer while it moves
    frames.push({ transform: `translateX(${x0 + (x1 - x0) * p}px) scaleX(${stretch})` });
  }
  lens.animate(frames, { duration: ms, easing: "linear" });
}

function open(view) {
  if (!state.view) scrolls[state.tab] = window.scrollY;
  move = move || "push"; state.view = view; view(); window.scrollTo(0, 0);
}
function close() { move = move || "pop"; state.view = null; refresh(); render(); window.scrollTo(0, scrolls[state.tab] || 0); }

function requestText(r) {
  if (r.kind === "profile") {
    const d = r.detail || {}, pic = d.photo ? "a new picture" : d.removePhoto ? "no picture" : null;
    if (d.name && pic) return `To be called ${d.name}, with ${pic}`;
    if (d.name) return `To be called ${d.name}`;
    return d.removePhoto ? "To remove their picture" : "For a new profile picture";
  }
  if (r.kind === "time") return `For ${minutes(r.detail.minutes || 15)} more${r.detail.name ? " on " + r.detail.name : ""}`;
  if (r.kind === "app") return `To use ${r.detail.name || r.detail.package || "a new app"}`;
  return `To visit ${r.detail.host || "a website"}`;
}

function requestRows(list) {
  // Asking for a new picture: the picture, so the parent sees it before deciding.
  return list.map((r) => tagged(row(r.kind === "profile" && (r.detail?.photo || r.detail?.removePhoto) ? avatar({ name: r.childName, photo: r.detail.photo || null }, 44) : null,
    h("div", { class: "grow" },
    h("div", { style: "font-weight:600" }, `${r.childName || "Your child"} is asking`),
    h("div", { class: "sub" }, requestText(r) + (r.note ? ` · “${r.note}”` : ""))),
  h("div", { class: "buttons" },
    h("button", { class: "btn small secondary", onclick: (e) => decide(r, false, e.currentTarget) }, "Don't Allow"),
    h("button", { class: "btn small", onclick: (e) => decide(r, true, e.currentTarget) }, "Allow"))), "request", r.id));
}

/** Marks an element with what it shows (data-request="12"), so live updates can tell which ones are new. */
function tagged(el, key, value) { el.dataset[key] = value; return el; }

/** Answers a request: a message says so, and its row folds away before the page is drawn again. */
async function decide(r, approve, btn) {
  const line = btn?.closest(".row");
  for (const b of line?.querySelectorAll("button") || []) b.disabled = true;
  try { await api("POST", `/v1/requests/${r.id}`, { decision: approve ? "approve" : "deny" }); }
  catch (e) { for (const b of line?.querySelectorAll("button") || []) b.disabled = false; return tell("Couldn't Answer the Request", e.message); }
  const who = r.childName || "Your child";
  toast(approve ? `Allowed. ${who} will see it.` : `Not allowed. ${who} will see it.`, approve ? "check" : "x");
  if (line && !still()) {
    line.style.overflow = "hidden";
    await line.animate([{ opacity: 1, height: line.offsetHeight + "px" }, { opacity: 0, height: "0px", minHeight: "0px", paddingTop: "0px", paddingBottom: "0px" }],
      { duration: 260, easing: "cubic-bezier(.4, 0, .2, 1)", fill: "forwards" }).finished.catch(() => {});
  }
  await refresh();
  if (state.view) state.view();
}

/**
 * The Family page on a phone: the day at a glance (screen time, alerts, requests) in one card, then each child
 * as a card with today's time and their week, the latest alerts, and Add Child.
 */
function familyPage() {
  if (wide.matches) return familyDashboard();
  const f = state.family;
  const kids = f?.children || [];
  const date = h("p", { class: "subtitle" }, new Date().toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long" }));
  if (!f && !state.loadError) return h("div", { class: "top" }, h("h1", { class: "large" }, familyTitle()), date, skeletonPhoneFamily());
  const today = alertsToday();
  const total = kids.reduce((sum, c) => sum + (c.todayMinutes || 0), 0);
  const counting = !!f && !overviewCounted;
  if (counting) overviewCounted = true;
  const cell = (mark, label, n, unit, onclick) => h(onclick ? "button" : "div", { class: "cell", type: onclick ? "button" : null, onclick },
    h("div", { class: "label" }, glyph(mark, 14, 2.2), label),
    h("div", { class: "num", "data-key": `phone:${label}`, "data-count": counting ? n : null, "data-unit": unit || null }, unit === "min" ? minutes(n) : String(n)));
  const when = (a) => a.occurredAt || a.receivedAt;
  const recent = state.alerts.filter((a) => a.level !== "info").sort((a, b) => when(b) - when(a)).slice(0, 3);
  return h("div", { class: "top" },
    h("h1", { class: "large" }, familyTitle()),
    date,
    state.loadError && !f ? h("div", { class: "error" }, state.loadError) : null,
    f ? h("div", { class: "glance" },
      cell("hourglass", "Screen Time", total, "min"),
      cell("bell", "Alerts", today.length, null, () => sideGo("alerts")),
      cell("message-square", "Requests", state.requests.length, null)) : null,
    sosSection(),
    attentionSection(kids),
    state.requests.length ? section("Requests", requestRows(state.requests)) : null,
    kids.length ? h("div", { class: "section" }, h("div", { class: "header", role: "heading", "aria-level": "2" }, "Children"), h("div", { class: "cards" }, kids.map(childCard)))
      : f ? section(null, [h("div", { class: "row center", style: "flex-direction:column;padding:24px" },
        h("div", { style: "font-weight:600" }, "Add Your First Child"),
        h("div", { class: "notice" }, "Then link their phone and choose their limits."))]) : null,
    recent.length ? section("Latest Alerts", [
      ...recent.map((a) => alertRow(a, () => open(() => alertPage(a.id, recent.map((x) => x.id), () => close())), { ago: true })),
      linkRow(() => sideGo("alerts"), h("div", { class: "grow" }, "See All Alerts")),
    ]) : null,
    f ? section(null, [buttonRow("Add Child", addChildDialog, false, "plus")]) : null);
}

// ---- a computer's screen: the sidebar and the overview -----------------------------------------------

/** Today's alerts worth a look (not ReThink's own notices). */
const alertsToday = () => state.alerts.filter((a) => a.level !== "info" && new Date(a.occurredAt || a.receivedAt).toDateString() === new Date().toDateString());

/**
 * The sidebar on a computer, drawn again with every page: ReThink, the three places the tab bar goes, each child
 * (with today's screen time), Add Child, and who's signed in. CSS shows it only on a wide screen once signed in.
 */
let side = null;
function sidebar() {
  document.body.classList.toggle("signed-in", !!state.token);
  if (!side) { side = h("aside", { class: "sidebar" }); document.body.prepend(side); }
  if (!state.token) { side.replaceChildren(); return; }
  const f = state.family;
  const here = state.view ? (state.childId ? "child:" + state.childId : "") : state.tab;
  const item = (key, mark, label, onclick, extra) => h("button", { type: "button", class: "side-item" + (here === key ? " on" : ""),
    "aria-current": here === key ? "page" : null, onclick }, mark, h("span", { class: "grow" }, label), extra || null);
  const unread = unreadCount();
  side.replaceChildren(
    h("div", { class: "brand" }, logo(), "ReThink"),
    h("nav", { class: "side-nav", "aria-label": "ReThink" },
      item("family", glyph("users", 18, 2), "Family", () => sideGo("family")),
      item("map", glyph("map", 18, 2), "Map", () => sideGo("map")),
      item("alerts", glyph("bell", 18, 2), "Alerts", () => sideGo("alerts"), unread ? h("span", { class: "count", "aria-label": `${unread} new` }, String(unread)) : null),
      item("settings", glyph("settings", 18, 2), "Settings", () => sideGo("settings"))),
    h("div", { class: "side-label" }, "Children"),
    h("nav", { class: "side-nav", "aria-label": "Children" },
      ...(f?.children || []).map((c) => item("child:" + c.id, avatar(c, 22), c.name, () => sideChild(c.id),
        c.todayMinutes ? h("small", { "aria-label": `${minutes(c.todayMinutes)} today` }, short(c.todayMinutes)) : null)),
      item("add", glyph("plus", 18, 2), "Add Child", addChildDialog)),
    f?.me ? h("div", { class: "side-foot" }, h("button", { type: "button", class: "side-me", title: "Edit Your Profile", onclick: myProfilePage }, avatar(f.me, 32),
      h("div", { class: "grow" }, h("div", { class: "who" }, f.me.name), h("div", { class: "sub" }, f.me.email)))) : "");
}


/** One of the three main pages: from the sidebar, from a child's page too, or from a button on the page. */
function sideGo(id) {
  if (!state.view && state.tab === id) return;
  if (!state.view) scrolls[state.tab] = window.scrollY;
  state.view = null;
  state.tab = id;
  move = "tab";
  render();
  window.scrollTo(0, scrolls[id] || 0);
  refresh();
}

/** A child's page, from the sidebar. */
function sideChild(id) {
  if (state.view && state.childId === id) return;
  move = "tab";
  open(() => childPage(id));
}

/** Each child's last 7 days, kept for 5 minutes so the overview can draw them again without asking each time. */
const weeks = {};
function week(id) {
  const w = weeks[id];
  if (w && Date.now() - w.at < 300_000) return Promise.resolve(w.days);
  return api("GET", `/v1/children/${id}/usage?days=7`).then((r) => { weeks[id] = { at: Date.now(), days: r.days }; return r.days; });
}

/** A child's week as small bars, today's in the text colour. */
function miniBars(id) {
  const el = h("div", { class: "mini", "aria-hidden": "true" });
  const fill = (days) => {
    const max = Math.max(60, ...days.map((d) => d.minutes));
    el.replaceChildren(...days.map((d, i) => h("i", { class: i === days.length - 1 ? "today" : "", style: `height:${Math.max(6, (d.minutes / max) * 100)}%` })));
  };
  if (weeks[id]) fill(weeks[id].days);
  week(id).then(fill).catch(() => {});
  return el;
}

/** "2 phones", or "1 phone · 1 computer" when ReThink for Computers checks their iPhone. */
function deviceCount(c) {
  const all = c.devices || [];
  const computers = all.filter((d) => d.platform === "computer").length;
  const phones = all.length - computers;
  if (!all.length) return "No phone linked";
  return [phones ? count(phones, "phone") : null, computers ? count(computers, "computer") : null].filter(Boolean).join(" · ");
}

/** A child on the overview: their phones and today's alerts, today's screen time and their week. */
function childCard(c) {
  const n = (c.devices || []).length;
  const about = [deviceCount(c), c.alertsToday ? count(c.alertsToday, "alert") + " today" : "No alerts today"];
  return h("button", { type: "button", class: "child-card", onclick: () => open(() => childPage(c.id)) },
    h("div", { class: "head" }, avatar(c, 40),
      h("div", { class: "grow" }, h("div", { class: "name" }, c.name), h("div", { class: "sub" }, n ? about.join(" · ") : "No phone linked"))),
    n ? h("div", { class: "foot" },
      h("div", {}, h("div", { class: "num", "data-key": `child:${c.id}` }, minutes(c.todayMinutes || 0)), h("div", { class: "sub" }, "Today")), miniBars(c.id))
      : h("div", { class: "foot" }, h("div", { class: "sub" }, `Link ${c.name}'s phone to see their screen time.`)));
}

let overviewCounted = false;
/**
 * The Family page on a computer: the day at a glance (screen time, alerts and requests), then each child as a
 * card with their week, and on the right what's waiting for you: requests and the latest alerts.
 */
function familyDashboard() {
  const f = state.family;
  const kids = f?.children || [];
  const today = alertsToday();
  const total = kids.reduce((sum, c) => sum + (c.todayMinutes || 0), 0);
  // The numbers count up the first time the overview is shown, not each time you come back to it.
  const counting = !!f && !overviewCounted;
  if (counting) overviewCounted = true;
  const number = (n, unit, key) => h("div", { class: "num", "data-key": `wide:${key}`, "data-count": counting ? n : null, "data-unit": unit || null }, unit === "min" ? minutes(n) : String(n));
  const stat = (mark, label, n, unit, sub, onclick, extra) => h(onclick ? "button" : "div", { class: "stat", type: onclick ? "button" : null, onclick },
    h("div", { class: "label" }, glyph(mark, 16, 2.2), label), number(n, unit, label), h("div", { class: "sub" }, sub), extra || null);
  // Something waiting has cards stacked behind it, out of sight until the pointer's over it, then fanning out.
  const stacked = (n, card) => (n ? h("div", { class: "stack" }, n > 1 ? h("i", { class: "far", "aria-hidden": "true" }) : null, h("i", { class: "near", "aria-hidden": "true" }), card) : card);
  // The children's pictures overlap, and slide apart under the pointer.
  const shown = kids.slice(0, 5);
  const faces = shown.length > 1 ? h("div", { class: "faces", "aria-hidden": "true" }, shown.map((c, i) => {
    const a = avatar(c, 28);
    a.style.setProperty("--k", String(shown.length - 1 - i));
    return a;
  })) : null;
  if (faces) requestAnimationFrame(() => { if (faces.parentElement) facesFit?.observe(faces.parentElement); });
  const when = (a) => a.occurredAt || a.receivedAt;
  const recent = state.alerts.filter((a) => a.level !== "info").sort((a, b) => when(b) - when(a)).slice(0, 5);
  const date = h("p", { class: "subtitle" }, new Date().toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long" }));
  if (!f && !state.loadError) return h("div", { class: "top wide-page" }, h("h1", { class: "large" }, familyTitle()), date, skeletonDashboard());
  return h("div", { class: "top wide-page" },
    h("h1", { class: "large" }, familyTitle()),
    date,
    state.loadError && !f ? h("div", { class: "error" }, state.loadError) : null,
    h("div", { class: "stats" },
      stat("hourglass", "Screen Time Today", total, "min", kids.length ? `Across ${count(kids.length, "child", "children")}` : "No children yet", null, faces),
      stacked(today.length, stat("bell", "Alerts Today", today.length, null, unreadCount() ? `${unreadCount()} unread` : today.length ? "See them in Alerts" : "Nothing worrying today", () => sideGo("alerts"))),
      stacked(state.requests.length, stat("message-square", "Requests", state.requests.length, null, state.requests.length ? "Waiting for you" : "None waiting"))),
    sosSection(),
    attentionSection(kids),
    h("div", { class: "dash" },
      h("div", { class: "section" }, h("div", { class: "header", role: "heading", "aria-level": "2" }, "Children"),
        h("div", { class: "cards" }, ...kids.map(childCard),
          h("button", { type: "button", class: "child-card add", onclick: addChildDialog }, glyph("plus", 20, 2.2), kids.length ? "Add Child" : "Add Your First Child"))),
      h("div", {},
        state.requests.length ? section("Requests", requestRows(state.requests)) : null,
        section("Latest Alerts", [
          ...(recent.length ? recent.map((a) => alertRow(a, () => open(() => alertPage(a.id, recent.map((x) => x.id), () => close())), { ago: true }))
            : [row(h("div", { class: "notice" }, "No alerts"))]),
          recent.length ? linkRow(() => sideGo("alerts"), h("div", { class: "grow" }, "See All Alerts")) : null,
        ].filter(Boolean)))));
}

/**
 * The children's pictures in the screen time card keep to the room beside the card's title: in a narrow window
 * they slide apart less under the pointer, and if even that's too wide, the first ones aren't shown, so the
 * pictures never cover the words.
 */
const facesFit = typeof ResizeObserver === "function" ? new ResizeObserver((seen) => {
  for (const { target } of seen) {
    if (target.isConnected) fitFaces(target); else facesFit.unobserve(target);
  }
}) : null;
function fitFaces(card) {
  const faces = card.querySelector(".faces"), label = card.querySelector(".label");
  if (!faces || !label || !faces.offsetParent) return; // not shown in this window's size
  const words = document.createRange();
  words.selectNodeContents(label);
  const room = card.getBoundingClientRect().right - 16 - words.getBoundingClientRect().right - 12;
  const all = [...faces.children], size = 28, overlap = 9, wide = (n) => n * (size - overlap) + overlap;
  let n = all.length;
  while (n > 1 && wide(n) + (n - 1) * 6 > room) n--; // room to slide apart at least a little
  all.forEach((a, i) => {
    a.style.display = i < all.length - n ? "none" : "";
    a.style.marginLeft = i === all.length - n ? "0" : "";
  });
  faces.style.setProperty("--spread", `${n > 1 ? Math.max(0, Math.min(12, (room - wide(n)) / (n - 1))) : 0}px`);
}

// A window made wider or narrower: the page is drawn again for its new size.
wide.addEventListener("change", () => { if (state.token) { if (state.view) state.view(); else render(); } });

/** An SOS from the last day, at the top of the Family tab until it's deleted from Alerts. */
// ---- the live map -------------------------------------------------------------------------------------

/**
 * The Map page: where each child's phone is, live while it's open (see map.js). It's kept rather than drawn again
 * every time the family's news is fetched, so the map doesn't flicker; it asks for where the phones are every
 * 10 seconds while it's on screen, which keeps them sending every 15 seconds.
 */
let mapView = null;
let mapCode = null;
function loadMap() {
  if (!document.querySelector('link[href="/vendor/maplibre/maplibre-gl.css"]')) document.head.append(h("link", { rel: "stylesheet", href: "/vendor/maplibre/maplibre-gl.css" }));
  return (mapCode ??= import("/map.js").catch((e) => { mapCode = null; throw e; }));
}
/** Shows the Map page: at a place ({ pin }), at a child ({ childId }), or as it was. */
function goMap(start) {
  if (start) { mapView?.live?.destroy(); mapView = null; state.mapStart = start; }
  if (state.view || state.tab !== "map") { state.view = null; scrolls[state.tab] = window.scrollY; state.tab = "map"; move = "tab"; render(); window.scrollTo(0, 0); }
}
function mapPage() {
  const dark = document.documentElement.dataset.theme === "dark";
  if (mapView && mapView.dark === dark) {
    document.querySelector(".map-shelf")?.remove(); // made early, out of sight (warmMap): it's shown now
    requestAnimationFrame(() => mapView?.live?.resize()); pollMap(); return mapView.page;
  }
  mapView?.live?.destroy();
  const start = state.mapStart || null;
  state.mapStart = null;
  const box = h("div", { class: "livemap" });
  const page = h("div", { class: "top wide-page map-page" }, h("h1", { class: "large" }, "Map"),
    h("p", { class: "subtitle" }, "Where your children's phones are."), box);
  const view = mapView = { page, dark, live: null, timer: 0, start };
  loadMap().then((m) => {
    if (mapView !== view) return;
    view.live = m.liveMap(box, { dark, photo: (c) => photoUrl(c.photo), notice: (text) => toast(text, "navigation") });
    pollMap();
  }).catch(() => box.replaceChildren(h("div", { class: "error", style: "margin:16px" }, "The map couldn't load. Check your internet connection, then try again.")));
  return page;
}
/**
 * The map made while the rest of the website is still loading, out of sight at the size it'll be shown, so the Map
 * tab opens with the map already drawn. (Where the phones are is only asked for once it's opened: asking makes
 * them send their place every few seconds.)
 */
function warmMap() {
  if (mapView || !state.token || !$app.animate) return;
  const shelf = h("div", { class: "map-shelf", "aria-hidden": "true", style: `width:${$app.clientWidth}px` });
  shelf.inert = true;
  document.body.append(shelf);
  shelf.append(mapPage());
}
async function pollMap() {
  const view = mapView;
  if (!view?.live) return;
  clearTimeout(view.timer);
  if (state.token && state.tab === "map" && !state.view && document.visibilityState === "visible") {
    try {
      const r = await api("POST", "/v1/family/live", {});
      if (mapView === view) { view.live.set(r, view.start ? { pin: view.start.pin, focus: view.start.childId } : {}); view.start = null; }
    } catch { /* offline for a moment: the next look tries again */ }
  }
  if (mapView === view) view.timer = setTimeout(pollMap, 10_000);
}
document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible" && state.tab === "map" && !state.view) pollMap(); });

/** Deletes an alert once the parent says so: its row folds away, then it's gone. */
async function deleteAlert(a, then) {
  const what = a.level === "sos" ? "This SOS alert" : "This alert";
  const choice = await ask("Delete This Alert?", `${what} from ${a.childName || "your child"} will be deleted for every parent in your family. This can't be undone.`,
    [{ label: "Cancel", value: null }, { label: "Delete", value: "delete", kind: "destructive" }]);
  if (choice !== "delete") return;
  try { await api("DELETE", `/v1/alerts/${a.id}`); } catch (e) { tell("Couldn't Delete the Alert", e.message); return; }
  state.alerts = state.alerts.filter((x) => x.id !== a.id);
  then();
  toast("Alert Deleted", "trash");
}

function sosSection() {
  const list = state.alerts.filter((a) => a.level === "sos" && Date.now() - a.receivedAt < 86400_000);
  if (!list.length) return null;
  return section("SOS", list.map((a) => row(icon("siren"),
    h("div", { class: "grow" }, h("div", { class: "sos-title" }, a.message),
      h("div", { class: "sub" }, `${ago(a.receivedAt)}${a.lat != null ? "" : " · location unknown"}`)),
    a.lat != null ? mapLink(a.lat, a.lon, a.message, a.occurredAt || a.receivedAt, true) : null)),
  "In an emergency, call 112 or 999.");
}

/** How long each kind can go without checking in before it's worth a look (as the server's QUIET). */
const QUIET_FOR = { android: 12 * 3600_000, ios: 3 * 86400_000, computer: 4 * 86400_000 };
/**
 * What's wrong with a phone or computer now: protections it says are off (a phone only reports the ones its
 * parent turned on), or no word from it for longer than it should be.
 */
function deviceTrouble(dev) {
  const out = Object.entries(dev.status?.protections || {}).filter(([, on]) => on === false).map(([k]) => PROTECTION_OFF[k] || `${k} off`);
  if (dev.lastSeen && Date.now() - dev.lastSeen > (QUIET_FOR[dev.platform] ?? QUIET_FOR.android)) {
    out.unshift(`${dev.platform === "computer" ? "Last checked" : "Last seen"} ${ago(dev.lastSeen)}`);
  }
  return out;
}
/**
 * Needs Attention: each phone with something switched off or gone quiet, kept at the top until it's put right
 * (an alert says once when it happens; this stays). On the Family page a row opens the child's page.
 */
function attentionSection(kids, link = true) {
  const rows = [];
  for (const c of kids) for (const dev of c.devices || []) {
    const trouble = deviceTrouble(dev);
    if (!trouble.length) continue;
    const words = [h("div", { class: "icon-box attention" }, glyph("triangle-alert", 18, 2.2)),
      h("div", { class: "grow" }, h("div", { class: "attention-title" }, dev.name), h("div", { class: "sub" }, trouble.join(" · ")))];
    rows.push(link ? linkRow(() => open(() => childPage(c.id)), ...words) : row(...words));
  }
  return rows.length ? section("Needs Attention", rows, "Fix these on the phone itself, or ask your child to.") : null;
}


/**
 * An alert: a title, a message and its buttons (side by side when there are two). Resolves with the value
 * of the button chosen, or null if it's dismissed with Escape. Used instead of the browser's own alert and confirm.
 */
function ask(title, message, buttons) {
  return new Promise((resolve) => {
    const finish = (value) => { dismiss(dlg); resolve(value); };
    const dlg = h("dialog", { class: "alert", role: "alertdialog", "aria-labelledby": "alert-title", oncancel: (e) => { e.preventDefault(); finish(null); } },
      h("div", { class: "inner" }, h("h2", { id: "alert-title" }, title), message ? h("p", {}, message) : null,
        h("div", { class: buttons.length === 2 ? "buttons" : "buttons stacked" }, buttons.map((b) =>
          h("button", { class: `btn ${b.kind || "secondary"}`, type: "button", onclick: () => finish(b.value) }, b.label)))));
    document.body.append(dlg);
    dlg.showModal();
    dlg.querySelector(".btn:not(.destructive)")?.focus();
  });
}
/** Closes a dialog with a quick fade, then takes it away. */
function dismiss(dlg) {
  if (dlg.classList.contains("closing")) return;
  if (reduceMotion.matches || !dlg.open) { dlg.close(); dlg.remove(); return; }
  dlg.classList.add("closing");
  setTimeout(() => { dlg.close(); dlg.remove(); }, CLOSE);
}
const confirmDestructive = (title, message, action) =>
  ask(title, message, [{ label: "Cancel", value: false }, { label: action, value: true, kind: "destructive" }]);
const tell = (title, message) => ask(title, message, [{ label: "OK", value: true, kind: "" }]);
/** Runs a button's action, telling the parent if it didn't work. */
const attempt = (what, run) => async (...args) => {
  try { await run(...args); } catch (e) { tell(what, e.message); }
};

function addChildDialog() {
  const err = errorBox();
  const name = h("input", { type: "text", placeholder: "First name" });
  const born = birthPicker(null);
  const dlg = h("dialog", { oncancel: (e) => { e.preventDefault(); dismiss(dlg); } }, h("form", {
    class: "inner", method: "dialog",
    onsubmit: async (e) => {
      e.preventDefault();
      try {
        const r = await api("POST", "/v1/children", { name: name.value, birthDate: born.read() ?? undefined });
        dismiss(dlg);
        await refresh();
        open(() => (DESKTOP ? whichPhonePage(r.child) : linkPage(r.child)));
      } catch (e2) { showError(err, e2); }
    },
  }, h("h1", { class: "large", style: "font-size:28px" }, "Add Child"),
  section(null, [row(name), dateRow(born)], "Optional"), err,
  h("div", { class: "buttons" }, h("button", { class: "btn secondary", type: "button", onclick: () => { dismiss(dlg); } }, "Cancel"),
    h("button", { class: "btn", type: "submit" }, "Add"))));
  document.body.append(dlg);
  dlg.showModal();
  name.focus();
}

/** The QR code a child's phone scans, black on a white card (cameras need dark on light, even in dark mode). */
function qrCard(text, label) {
  try {
    const code = QR.svg(text, label);
    // A whole number of screen pixels for each square keeps every square the same size.
    const n = code.viewBox.baseVal.width, dpr = window.devicePixelRatio || 1;
    code.style.width = `${Math.max(n, Math.floor((212 * dpr) / n) * n) / dpr}px`;
    return h("div", { class: "qr" }, code);
  } catch {
    return null; // the six numbers still work
  }
}

// Linking a phone: a code for the child's phone, then approving it.
/** In ReThink for Computers (the desktop app), which shows this website as its dashboard. */
const DESKTOP = !!window.RETHINK_DESKTOP?.iphoneChecks;
/** A newer desktop app: its iPhone checks are a page here (iphoneChecksPage) rather than a window of their own. */
const DESKTOP_PAGE = DESKTOP && !!window.RETHINK_DESKTOP?.iphonePage && !!window.__TAURI_INTERNALS__?.invoke;
/** One of the desktop app's commands for its iPhone Checks page. Fails with its { code, message }. */
const desktop = (command, args) => window.__TAURI_INTERNALS__.invoke(command, args || {}).catch((e) => {
  throw Object.assign(new Error(e?.message || String(e)), { code: e?.code });
});

/** In the desktop app, straight after Add Child: an iPhone can also be checked from this computer, so it asks which. */
function whichPhonePage(child) {
  const choice = (mark, title, sub, go) => linkRow(go, icon(mark), h("div", { class: "grow" }, h("div", {}, title), h("div", { class: "sub" }, sub)));
  show(nav("", close), h("h1", { class: "large" }, `What Phone Does ${child.name} Use?`),
    h("p", { class: "subtitle" }, "Each works a little differently, so ReThink sets it up to suit."),
    section(null, [
      choice("smartphone", "iPhone", `Link ${child.name}'s iPhone, then check its messages from this computer`, () => open(() => linkPage(child))),
      choice("smartphone", "Android", `Link ${child.name}'s phone`, () => open(() => linkPage(child))),
    ]));
}

/**
 * In the desktop app: checking a child's iPhone from this computer, as Bark's computer app does. A link code for
 * this computer is handed to the app (by going to /desktop/iphone, which the app catches; the page stays here), and
 * when the app claims it, it's approved here, as the parent is the one at this computer. The app's own window then
 * asks the iPhone questions: the cable, trusting this computer, and the backups' password.
 */
function desktopIphonePage(child) {
  let offer = null, timer = null, done = false;
  const current = state.view;
  const err = errorBox();
  const back = () => { clearInterval(timer); close(); };
  const finished = () => show(nav("", back), h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, successCheck(),
    h("h1", { class: "large" }, "This Computer Is Linked"),
    h("p", { class: "subtitle" }, `Now follow the steps in ReThink's iPhone Checks window: connect ${child.name}'s iPhone to this computer with a cable, tap Trust on the iPhone, and ReThink sets up its backups. After that, it checks over Wi-Fi.`),
    h("button", { class: "btn", onclick: back }, "Done")));
  const poll = async () => {
    if (state.view !== current || done) return clearInterval(timer);
    try {
      const link = (await api("GET", `/v1/links/${offer.id}`)).link;
      if (link?.status === "claimed" && link.device?.platform === "computer") {
        await api("POST", `/v1/links/${link.id}/approve`);
        done = true;
        clearInterval(timer);
        await refresh();
        finished();
      }
    } catch { /* keep trying */ }
  };
  const go = h("button", { class: "btn", onclick: async () => {
    go.disabled = true;
    try {
      offer = await api("POST", `/v1/children/${child.id}/links`);
      location.href = `/desktop/iphone?code=${encodeURIComponent(offer.code)}`;
      clearInterval(timer);
      timer = setInterval(poll, 2000);
      go.textContent = "Setting Up…";
    } catch (e) { showError(err, e); go.disabled = false; }
  } }, "Set Up on This Computer");
  show(nav("", back), h("h1", { class: "large" }, `Check ${child.name}'s iPhone From This Computer`),
    h("p", { class: "subtitle" }, `This computer backs up ${child.name}'s iPhone over Wi-Fi, encrypted, and checks its messages and pictures for bullying and other worries. Everything is read on this computer: only alerts are sent to ReThink.`),
    section("You'll Need", [
      row(icon("smartphone"), h("div", { class: "grow" }, h("div", {}, `${child.name}'s iPhone and its cable`), h("div", { class: "sub" }, "Once, to connect it the first time"))),
      row(icon("lock"), h("div", { class: "grow" }, h("div", {}, "The iPhone's passcode"), h("div", { class: "sub" }, "To tap Trust on the iPhone"))),
      row(icon("globe"), h("div", { class: "grow" }, h("div", {}, "The same Wi-Fi"), h("div", { class: "sub" }, "The iPhone is checked when it's on the same Wi-Fi as this computer"))),
    ]),
    err, h("div", { class: "buttons" }, h("button", { class: "btn secondary", onclick: back }, "Not Now"), go));
}

/**
 * In the desktop app: Computer Setup, from a child's page. Checking the child's iPhone from this computer, as Bark's
 * computer app does, as a page here (the app used to open a window of its own): linking this computer (a code made
 * here and approved here, as the parent is the one at this computer), the iPhone's first connection by cable, its
 * encrypted backups, then how its checks are going. The app does the work; this page asks it how it's going every
 * second or so while it's open.
 */
function iphoneChecksPage(child) {
  const current = state.view;
  const back = () => open(() => childPage(child.id));
  let st = null, shown = "", timer = null, busy = "", note = "", askPassword = false, result = "";
  const err = errorBox();
  const here = () => state.view === current;
  const STAGES = { finding: "Looking for the iPhone…", "backing-up": "Backing up the iPhone…", reading: "Reading messages…", sending: "Telling ReThink…" };
  const SERVICE = {
    windows: "To reach an iPhone by cable, Windows needs Apple Devices: install it from the Microsoft Store, then try again.",
    linux: "To reach an iPhone by cable, Linux needs usbmuxd (on Ubuntu: sudo apt install usbmuxd), then try again.",
    macos: "Your Mac couldn't reach the iPhone. Check the cable, then try again.",
  };
  const ago = (secs) => {
    if (!secs) return "never";
    const d = Math.max(0, Date.now() / 1000 - secs);
    if (d < 90) return "just now";
    if (d < 3600) return `${Math.round(d / 60)} minutes ago`;
    if (d < 86400) { const n = Math.round(d / 3600); return `${n} hour${n === 1 ? "" : "s"} ago`; }
    const n = Math.round(d / 86400);
    return `${n} day${n === 1 ? "" : "s"} ago`;
  };
  const soon = (secs) => {
    const d = secs - Date.now() / 1000;
    if (d < 90) return "soon";
    if (d < 3600) return `in ${Math.round(d / 60)} minutes`;
    const n = Math.round(d / 3600);
    return `in about ${n} hour${n === 1 ? "" : "s"}`;
  };
  /** Runs one of the app's steps, the button saying it's working, and what went wrong under it. */
  const step = (name, run) => async () => {
    if (busy) return;
    busy = name; err.hidden = true; result = ""; draw(true);
    clearTimeout(timer); timer = setTimeout(tick, 500); // asked every second while it runs (the iPhone's Trust, say)
    try { await run(); } catch (e) { if (here()) showError(err, e); }
    busy = ""; await look(); draw(true);
  };
  const button = (name, label, run, cls = "btn") => h("button", { class: cls, disabled: !!busy, onclick: step(name, run) }, busy === name ? "Working…" : label);
  const otherChild = () => st && ["connect", "backups", "home"].includes(st.screen) && st.childName && st.childName !== child.name;

  // Linking: a code for this computer, claimed by the app, then approved here.
  const link = async () => {
    const offer = await api("POST", `/v1/children/${child.id}/links`);
    await desktop("claim", { code: offer.code });
    for (let i = 0; i < 30 && here(); i++) {
      const l = (await api("GET", `/v1/links/${offer.id}`)).link;
      if (l?.status === "claimed" && l.device?.platform === "computer") {
        await api("POST", `/v1/links/${l.id}/approve`);
        break;
      }
      await new Promise((r) => setTimeout(r, 1000));
    }
    for (let i = 0; i < 10 && here(); i++) {
      const s = await desktop("claim_status");
      if (s === "approved") break;
      if (s.startsWith("ended")) throw new Error(s === "ended:declined" ? "The link was declined." : "That code ran out. Try again.");
      await new Promise((r) => setTimeout(r, 1000));
    }
    childCache.delete(child.id);
    refresh();
  };
  const pair = async () => {
    try { await desktop("pair"); } catch (e) { if (e.code === "no-service") e.message = SERVICE[st?.os] || e.message; throw e; }
  };
  const backups = async () => {
    try { await desktop("prepare_backups", { password: askPassword ? passwordBox.value : null }); }
    catch (e) { if (e.code === "backup-password" && !askPassword) { askPassword = true; return; } throw e; }
  };
  const check = async () => {
    try {
      const r = await desktop("check_now");
      result = r.alerts ? `Done: ${r.alerts} alert${r.alerts === 1 ? "" : "s"} sent to ReThink.` : `Done: ${r.messages} new message${r.messages === 1 ? "" : "s"} checked, nothing worrying.`;
    } catch (e) { if (e.code !== "unlinked" && e.code !== "not-trusted") throw e; }
  };
  const unlink = async () => {
    if (!(await confirmDestructive("Unlink This Computer?", `It stops checking ${st?.childName || child.name}'s iPhone, and its backup on this computer is deleted.`, "Unlink"))) return;
    await desktop("unlink");
    childCache.delete(child.id);
    refresh();
  };
  const passwordBox = h("input", { class: "field", type: "password", placeholder: "Backup password", autocomplete: "off", "aria-label": "The iPhone's backup password" });

  const screens = {
    link: () => [
      h("h1", { class: "large" }, `Check ${child.name}'s iPhone From This Computer`),
      h("p", { class: "subtitle" }, `This computer backs up ${child.name}'s iPhone over Wi-Fi, encrypted, and checks its messages and pictures for bullying and other worries. Everything is read on this computer: only alerts are sent to ReThink.`),
      section("You'll Need", [
        row(icon("smartphone"), h("div", { class: "grow" }, h("div", {}, `${child.name}'s iPhone and its cable`), h("div", { class: "sub" }, "Once, to connect it the first time"))),
        row(icon("lock"), h("div", { class: "grow" }, h("div", {}, "The iPhone's passcode"), h("div", { class: "sub" }, "To tap Trust on the iPhone"))),
        row(icon("globe"), h("div", { class: "grow" }, h("div", {}, "The same Wi-Fi"), h("div", { class: "sub" }, "The iPhone is checked when it's on the same Wi-Fi as this computer"))),
      ]),
      err, h("div", { class: "buttons" }, button("link", "Set Up on This Computer", link)),
    ],
    approve: () => [
      h("h1", { class: "large" }, "Linking This Computer"),
      h("p", { class: "subtitle" }, `Waiting for this computer to be approved for ${st.childName || child.name}.`),
      err, h("div", { class: "buttons" }, button("cancel", "Start Again", () => desktop("cancel_claim"), "btn secondary")),
    ],
    connect: () => [
      h("h1", { class: "large" }, `Connect ${child.name}'s iPhone`),
      h("p", { class: "subtitle" }, "Only the first time: after this, ReThink checks it over Wi-Fi."),
      section(null, [
        [`Connect ${child.name}'s iPhone to this computer with a cable.`, "smartphone"],
        ["Unlock the iPhone.", "lock-open"],
        ["When it asks, tap Trust and enter the iPhone's passcode.", "badge-check"],
      ].map(([t, g]) => row(icon(g), h("div", { class: "grow" }, t)))),
      st.live.waiting ? h("p", { class: "shimmer-text" }, st.live.waiting === "unlock" ? "Unlock the iPhone to go on…" : "On the iPhone, tap Trust, then enter its passcode…") : null,
      err, h("div", { class: "buttons" }, button("pair", "Find the iPhone", pair)),
    ],
    backups: () => [
      h("h1", { class: "large" }, "Encrypted Backups"),
      h("p", { class: "subtitle" }, `ReThink reads ${st.iphone?.name || "the iPhone"}'s messages from a backup on this computer. The backup is encrypted, with a password only this computer has. The iPhone asks for its passcode to allow it.`),
      askPassword ? section("Backup Password", [row(icon("lock"), h("div", { class: "grow" }, passwordBox))],
        "This iPhone's backups already have a password, set on a computer before. Type it so ReThink can read them. It stays on this computer.") : null,
      err, h("div", { class: "buttons" }, button("backups", askPassword ? "Continue" : "Turn On Encrypted Backups", backups)),
    ],
    home: () => {
      const live = st.live;
      return [
        h("h1", { class: "large" }, `${st.childName || child.name}'s iPhone`),
        h("p", { class: "subtitle" }, [st.iphone?.name && st.iphone.name !== `${st.childName || child.name}'s iPhone` ? `“${st.iphone.name}”` : null,
          st.iphone?.ios ? `iOS ${st.iphone.ios}` : null].filter(Boolean).join(" · ") || "Checked from this computer"),
        section(null, [
          live.checking
            ? row(icon("clock"), h("div", { class: "grow" }, h("div", {}, "Checking now"), h("div", { class: "sub" }, STAGES[live.stage] || ""),
              h("div", { class: "progress" + (live.stage === "finding" ? " unknown" : "") }, h("div", { style: `width:${live.progress || 0}%` }))))
            : row(icon(st.lastError ? "globe" : "check-check"), h("div", { class: "grow" }, h("div", {}, `Checked ${ago(st.lastCheck)}`),
              h("div", { class: "sub" }, st.lastError || `Next check ${soon(st.nextCheck)}`))),
          row(icon("clock"), h("div", { class: "grow" }, h("div", {}, "Every 4 hours"), h("div", { class: "sub" }, "When the iPhone is on the same Wi-Fi as this computer"))),
          row(icon("shield-check"), h("div", { class: "grow" }, h("div", {}, "Messages and pictures"), h("div", { class: "sub" }, `Messages and WhatsApp${st.photos ? ", and pictures in them, when Photo Checks are on" : ""}`))),
        ], "Everything is read on this computer. Only alerts are sent to ReThink."),
        err,
        h("div", { class: "buttons" }, h("button", { class: "btn", disabled: !!busy || live.checking, onclick: step("check", check) }, busy === "check" || live.checking ? "Checking…" : "Check Now")),
        result ? h("p", { class: "notice", style: "margin:10px 4px 0" }, result) : null,
        h("div", { style: "height:28px" }),
        section(null, [row(icon("monitor"), h("div", { class: "grow" }, h("div", {}, "Open at Login"), h("div", { class: "sub" }, "Keeps checking after a restart")),
          toggle(st.autostart, async (on) => { st.autostart = await desktop("set_autostart", { on }).catch(() => !on); draw(true); }))]),
        section(null, [buttonRow("Unlink This Computer", step("unlink", unlink), true)]),
      ];
    },
  };

  /** Drawn again only when what it shows changes ([force]: a step just started or ended), so clicks land. */
  const draw = (force) => {
    if (!here()) return;
    const screen = !st ? "loading" : otherChild() ? "other" : st.screen;
    const key = JSON.stringify([screen, st?.live, st?.lastCheck, st?.lastError, st?.autostart, busy, askPassword, result, Math.floor(Date.now() / 60000)]);
    if (!force && key === shown) return;
    shown = key;
    const body = screen === "loading" ? [h("p", { class: "shimmer-text" }, "Loading…")]
      : screen === "other" ? [h("h1", { class: "large" }, "This Computer Checks Another iPhone"),
        h("p", { class: "subtitle" }, `This computer checks ${st.childName}'s iPhone. To check ${child.name}'s instead, unlink it on ${st.childName}'s page first.`)]
      : screens[screen]();
    show(nav("", back), ...body);
    if (askPassword && screen === "backups") setTimeout(() => passwordBox.focus(), 50);
  };
  const look = async () => {
    try { st = await desktop("status"); } catch (e) { if (!st) { st = null; showError(err, e); } }
  };
  const tick = async () => {
    if (!here()) return clearTimeout(timer);
    await look();
    draw();
    timer = setTimeout(tick, st?.live?.checking || busy ? 1000 : 3000);
  };
  draw(true);
  tick();
}

/** The desktop app's tray menu, iPhone Checks: this page, for the child this computer checks (or the only child). */
window.RETHINK_OPEN_IPHONE = async () => {
  if (!DESKTOP_PAGE || !state.family) return;
  const kids = state.family.children || [];
  const st = await desktop("status").catch(() => null);
  const c = kids.find((k) => k.name === st?.childName) || (kids.length === 1 ? kids[0] : null);
  if (c) open(() => iphoneChecksPage(c));
};

async function linkPage(child) {
  state.childId = child.id;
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
      ? h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, successCheck(), h("h1", { class: "large" }, link?.device?.platform === "computer" ? "Computer Linked" : "Phone Linked"),
        h("p", { class: "subtitle" }, link?.device?.platform === "computer"
          ? `${link.device.name} will check ${child.name}'s iPhone. Next, connect the iPhone to it with a cable: the app shows you how.`
          : `${link?.device?.name || "The phone"} now belongs to ${child.name}. Next, ${child.name} turns on ${link?.device?.platform === "android" ? "ReThink Protection" : "ReThink Keyboard"}: the app shows them how.`),
        DESKTOP && link?.device?.platform === "ios"
          ? h("div", { class: "buttons" }, h("button", { class: "btn secondary", onclick: back }, "Not Now"),
            h("button", { class: "btn", onclick: () => { clearInterval(timer); open(() => (DESKTOP_PAGE ? iphoneChecksPage(child) : desktopIphonePage(child))); } }, "Next"))
          : h("button", { class: "btn", onclick: back }, "Done"))
      : page.startsWith("claimed")
        ? h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, link.device.platform === "computer" ? "Approve This Computer?" : "Approve This Phone?"),
          h("p", { class: "subtitle" }, link.device.platform === "computer"
            ? `“${link.device.name}” wants to check ${child.name}'s iPhone${link.device.model ? ` (${link.device.model})` : ""}. Only approve it if it's your computer and it's in front of you.`
            : `“${link.device.name}” wants to link to ${child.name}${link.device.model ? ` (${link.device.model})` : ""}. Only approve it if it's ${child.name}'s phone and it's in front of you.`),
          h("div", { class: "buttons" }, h("button", { class: "btn secondary", onclick: () => decideLink(false) }, "Don't Allow"),
            h("button", { class: "btn", onclick: () => decideLink(true) }, "Approve")))
        : h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, `Link ${child.name}'s Phone`),
          h("p", { class: "subtitle" }, `On ${child.name}'s phone, open ReThink and choose to set up a child's phone, then scan this code with the phone's camera or type the numbers. To check an iPhone from your computer, type the numbers into ReThink for Computers.`),
          offer ? qrCard(offer.url, `QR code for linking ${child.name}'s phone`) : null,
          offer ? digits(offer.code) : h("p", {}, "…"),
          countdown ? h("p", { class: "shimmer-text" }, `Waiting for ${child.name}'s phone…`) : null,
          countdown || (offer ? h("button", { class: "btn small", onclick: start }, "Make a New Code") : null)));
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
    } catch (e) { tell("Couldn't Reach ReThink", e.message); start(); }
  };
  const current = state.view;
  timer = setInterval(poll, 2000);
  await start();
}

// One child: like Screen Time's page for a family member.
/**
 * Each child's page as last fetched ([details, week]), so it opens at once, in one smooth movement, rather than
 * holding the last page and then fading up over grey shapes. Fetched for every child when the family first loads,
 * and fetched again each time a page opens (what's new is then drawn in place, without moving).
 */
const childCache = new Map();
/**
 * The Family tab's title: the family's name, remembered on this device so the loading page shows it too and the
 * real page takes its place without the words changing (forgotten on signing out).
 */
function familyTitle() {
  const name = state.family?.family?.name;
  if (name) localStorage.setItem("rethink.familyName", name);
  return name || (state.token && localStorage.getItem("rethink.familyName")) || "Family";
}
const policySavedAt = {}; // when each child's settings were last changed here, so a fetch just after doesn't undo them
const fetchChild = (id) => Promise.all([api("GET", `/v1/children/${id}`), api("GET", `/v1/children/${id}/usage?days=7`)])
  .then((got) => {
    const had = childCache.get(id);
    if (had && Date.now() - (policySavedAt[id] || 0) < 6000) got[0].child.policy = had[0].child.policy;
    childCache.set(id, got);
    return got;
  });

async function childPage(id, fresh = null) {
  const current = state.view;
  state.childId = id;
  const cached = fresh || childCache.get(id);
  // Opening the page, the last one stays until this one's ready; only if that's slow do grey shapes stand in for
  // it, and the page then fades up over them. Drawn again (after giving time, say), it just changes.
  const arriving = move;
  let shaped = false;
  const slow = arriving && !cached ? setTimeout(() => {
    if (state.view !== current) return;
    shaped = true;
    move = arriving;
    // (A hidden Edit button holds the place of the real one, so nothing under it moves when the page comes.)
    show(nav("", close, h("button", { class: "action", type: "button", disabled: true, style: "visibility:hidden", "aria-hidden": "true" }, "Edit")),
      skeletonPage(state.family?.children?.find((x) => x.id === id)));
  }, 400) : 0;
  let d, week, apps;
  if (cached) {
    [d, week] = cached;
    // Drawn from last time; once the latest arrives, anything that's changed is drawn again where it is.
    if (!fresh) fetchChild(id).then((got) => {
      if (state.view === current && JSON.stringify(got) !== JSON.stringify(cached)) { move = null; childPage(id, got); }
    }).catch(() => {});
  } else {
    try {
      [d, week] = await fetchChild(id);
    } catch (e) { clearTimeout(slow); show(nav("", close), h("div", { class: "error" }, e.message)); return; }
    clearTimeout(slow);
    if (state.view !== current) return;
  }
  move = shaped ? "reveal" : arriving;
  const c = d.child;
  const p = c.policy;
  const hasIPhone = (c.devices || []).some((x) => x.platform === "ios");
  let saveTimer;
  const save = () => {
    clearTimeout(saveTimer);
    policySavedAt[id] = Date.now();
    saveTimer = setTimeout(() => api("PUT", `/v1/children/${id}/policy`, { policy: p }).catch((e) => tell("Couldn't Save the Change", e.message)), 500);
  };
  const set = (fn) => (v) => { fn(v); save(); };
  let risen = !!fresh; // the bars rise from the bottom when the page opens, not each time it's drawn again
  let picked = week.days.length - 1; // the week's last day is today; tapping another day's bar shows that day
  const draw = () => {
    const max = Math.max(60, ...week.days.map((x) => x.minutes));
    const st = p.screenTime;
    const counted = week.days.some((x) => x.minutes > 0);
    const dayName = h("div", { class: "notice" }), total = h("div", { class: "big" }), extra = h("div", { class: "notice" });
    let appRows = [];
    const giveRow = row(h("div", { class: "grow" }, "Give Extra Time Today"), ruler(steps(5, 240, 5), null,
          attempt("Couldn't Give Extra Time", async (m) => {
            await api("POST", `/v1/children/${id}/bonus`, { minutes: m });
            toast(`${c.name} has ${minutes(m)} more today`, "hourglass");
            childPage(id, await fetchChild(id));
          }), { say: minutes, mark: (m) => (m % 30 ? null : short(m)), action: "Give Time", start: 30 }));
    // Extra time given today can be taken back, up to all of it.
    const given = d.today.bonusMinutes || 0;
    const takeRow = given > 0 ? row(h("div", { class: "grow" }, "Take Away Extra Time"), ruler(steps(5, Math.max(5, given - (given % 5)), 5, given).filter((m) => m <= given), null,
          attempt("Couldn't Take Away Time", async (m) => {
            await api("POST", `/v1/children/${id}/bonus`, { minutes: -m });
            toast(m >= given ? `${c.name}'s extra time is gone` : `${c.name} has ${minutes(m)} less today`, "hourglass");
            childPage(id, await fetchChild(id));
          }), { say: minutes, mark: (m) => (m % 30 ? null : short(m)), action: "Take Away", start: given })) : null;
    const showDay = (i, fade) => {
      const x = week.days[i], last = week.days.length - 1, isToday = i === last;
      const said = [isToday ? "Today" : i === last - 1 ? "Yesterday" : DAYS[new Date(x.day + "T12:00:00").getDay()], minutes(isToday ? d.today.minutes : x.minutes)];
      [dayName.textContent, total.textContent] = said;
      extra.textContent = isToday && d.today.bonusMinutes ? `Includes ${minutes(d.today.bonusMinutes)} of extra time` : "";
      extra.hidden = !extra.textContent;
      for (const r of appRows) r.remove();
      appRows = (x.apps || []).slice(0, 3).map((a) => row(h("div", { class: "grow" }, a.name), h("div", { class: "value" }, minutes(a.minutes))));
      if (!appRows.length && counted) appRows = [row(h("div", { class: "grow notice" }, isToday ? "No screen time yet today" : "No screen time counted"))];
      giveRow.before(...appRows);
      bars.forEach((b, k) => { b.classList.toggle("today", k === i); b.setAttribute("aria-pressed", String(k === i)); });
      if (fade) for (const el of [dayName, total, ...appRows]) el.animate?.([{ opacity: 0.3 }, { opacity: 1 }], { duration: 180, easing: "ease-out" });
    };
    const bars = week.days.map((x, i) => h("button", { type: "button", class: "bar", style: `height:${(x.minutes / max) * 100}%`,
      "aria-label": `${DAYS[new Date(x.day + "T12:00:00").getDay()]}: ${minutes(x.minutes)}`,
      onclick: () => { if (picked !== i) { picked = i; showDay(i, !reduceMotion.matches); } } }));
    const chart = counted ? h("div", { class: "bars" + (risen ? "" : " rise") }, week.days.map((x, i) => h("div", {},
      h("span", { class: "track" }, bars[i]), h("small", { "aria-hidden": "true" }, DAYS[new Date(x.day + "T12:00:00").getDay()].slice(0, 1))))) : null;
    // Once they've risen they stay up: nothing can start the rise over (the page being left is a moved copy).
    chart?.addEventListener("animationend", (e) => { if (e.target === bars[bars.length - 1]) chart.classList.remove("rise"); });
    const summary = h("div", { class: "row", style: "display:block" }, dayName, total, extra, chart);
    const screenTime = section("Screen Time", [summary, giveRow, takeRow], hasIPhone ? `For an iPhone, see Settings › Screen Time › ${c.name} on your iPhone.` : null);
    showDay(picked, false);
    // Their picture or the Edit button: their name and picture.
    const edit = () => childProfilePage(c);
    // (In ReThink for Computers, beside the sidebar, the window's own buttons are where Edit is: it moves beside the name.)
    show(nav("", close, h("button", { class: "action nav-edit", type: "button", onclick: edit }, "Edit")),
      h("div", { class: "hero wide-page" }, h("button", { class: "face-button", type: "button", title: `Edit ${c.name}'s Profile`, onclick: edit }, avatar(c, 84)),
        h("div", {}, h("h2", {}, c.name), ageOf(c) != null ? h("p", {}, `Age ${ageOf(c)}`) : null),
        h("button", { class: "action hero-edit", type: "button", onclick: edit }, "Edit")),
      attentionSection([c], false) ? h("div", { class: "wide-page" }, attentionSection([c], false)) : null,
      // Two columns on a computer: screen time and limits on the left, everything else on the right.
      h("div", { class: "cols wide-page" }, h("div", { class: "col" },
      screenTime,
      section((c.devices || []).some((d) => d.platform === "computer") ? "Phones and Computers" : "Phones", [
        ...(c.devices || []).map((dev) => row(
          h("div", { class: "grow" }, h("div", {}, dev.name), h("div", { class: "sub" }, [dev.platform === "computer" ? `Checks ${c.name}'s iPhone` : null,
            `${dev.platform === "computer" ? "Checked" : "Seen"} ${ago(dev.lastSeen)}`,
            dev.status?.battery != null ? `${Math.round(dev.status.battery * 100)}% battery` : null,
            dev.status?.keyboardUsedAt ? `Keyboard used ${ago(dev.status.keyboardUsedAt)}` : null,
            ...Object.entries(dev.status?.protections || {}).filter(([, v]) => !v).map(([k]) => PROTECTION_OFF[k] || `${k} off`)].filter(Boolean).join(" · "))),
          h("div", { class: "device-actions" }, dev.platform === "android" ? lockButton(dev) : null,
          dev.platform === "computer" ? null : h("button", { class: "btn small secondary", onclick: attempt("Couldn't Play a Sound", async (e) => {
            const b = e.currentTarget;
            await api("POST", `/v1/devices/${dev.id}/commands`, { kind: "ring" });
            swapText(b, "Sent");
            setTimeout(() => swapText(b, "Play Sound"), 2500);
          }) }, "Play Sound"),
          h("button", { class: "btn small secondary destructive", onclick: attempt("Couldn't Unlink the Phone", async () => {
            if (await confirmDestructive(`Unlink ${dev.name}?`, `Its alerts, limits and location stop. To link it again, you'll need it in your hands and a new code.`, "Unlink")) {
              await api("DELETE", `/v1/devices/${dev.id}`);
              toast(`${dev.name} was unlinked`);
              childPage(id, await fetchChild(id));
            }
          }) }, "Unlink")))),
        buttonRow("Add Phone", () => open(() => linkPage(c)), false, "plus"),
        DESKTOP_PAGE ? buttonRow("Computer Setup", () => open(() => iphoneChecksPage(c)), false, "monitor")
          : DESKTOP && !c.devices?.some((x) => x.platform === "computer")
            ? buttonRow("Check iPhone From This Computer", () => open(() => desktopIphonePage(c)), false, "monitor") : null,
      ].filter(Boolean)),
      d.requests.length ? section("Requests", requestRows(d.requests.map((r) => ({ ...r, childName: c.name })))) : null,
      section("Limits", [
        row(icon("hourglass"), h("div", { class: "grow" }, "Daily Limits"), toggle(st.enabled, set((v) => { st.enabled = v; draw(); }))),
        ...(st.enabled ? DAYS.map((day, i) => row(h("div", { class: "grow" }, day),
          ruler(steps(15, 600, 15, st.dailyMinutes[i]), st.dailyMinutes[i] ?? null, (m) => { st.dailyMinutes[i] = m; save(); },
            { say: minutes, mark: (m) => (m % 60 ? null : short(m)), none: "No limit", start: 120, gap: 12 }))) : []),
      ]),
      scheduleSection("Downtime", "moon", st.downtime, save, draw),
      section(null, [linkRow(() => open(() => routinesPage(c, p, save)), icon("calendar-clock"), h("div", { class: "grow" }, h("div", {}, "Routines"),
        h("div", { class: "sub" }, "Your own times, like homework or dinner")),
        h("div", { class: "value" }, st.routines?.length ? String(st.routines.filter((r) => r.enabled).length) + " on" : "None"))]),
      section("Activity", [
        linkRow(() => open(() => timelinePage(c)), icon("activity"), h("div", { class: "grow" }, h("div", {}, "Timeline"),
          h("div", { class: "sub" }, "Their day in order: places, websites, videos, alerts"))),
        linkRow(() => open(() => historyPage(c)), icon("history"), h("div", { class: "grow" }, h("div", {}, "Web & YouTube History"),
          h("div", { class: "sub" }, "Websites, videos and searches · Android"))),
      ])),
      h("div", { class: "col" },
      section("Apps", [
        row(icon("badge-check"), h("div", { class: "grow" }, "Approve New Apps"), toggle(p.apps.approveNew, set((v) => { p.apps.approveNew = v; }))),
        linkRow(async () => { apps = apps || (await api("GET", `/v1/children/${id}/apps`)).apps; open(() => appsPage(c, p, apps, save)); },
          icon("layout-grid"), h("div", { class: "grow" }, "App Limits & Blocking"),
          // Each part kept whole ("0\u00a0limits"), so when it's short of room it breaks at the dot.
          h("div", { class: "value" }, [count(Object.keys(p.apps.limits).length, "limit"), count(p.apps.blocked.length, "blocked", "blocked")].map((t) => t.replace(" ", "\u00a0")).join(" · "))),
        linkRow(async () => { apps = apps || (await api("GET", `/v1/children/${id}/apps`)).apps; open(() => categoryPage(c, p, apps, save)); },
          icon("shapes"), h("div", { class: "grow" }, "Category Limits"),
          h("div", { class: "value" }, Object.keys(p.apps.categoryLimits).length ? count(Object.keys(p.apps.categoryLimits).length, "limit") : "None")),
      ]),
      section("Websites", [
        row(icon("shield"), h("div", { class: "grow" }, "Block Adult Websites"), toggle(p.web.blockAdult, set((v) => { p.web.blockAdult = v; }))),
        row(icon("globe"), h("div", { class: "grow" }, "SafeSearch"), toggle(p.web.safeSearch, set((v) => { p.web.safeSearch = v; }))),
        row(icon("check"), h("div", { class: "grow" }, "Only Allowed Websites"), toggle(p.web.allowListOnly, set((v) => { p.web.allowListOnly = v; draw(); }))),
        hostRow(p.web.allowListOnly ? "Allowed" : "Always Allow", p.web.allowed, save, draw, p.web.blocked, "Never Allow"),
        p.web.allowListOnly ? null : hostRow("Never Allow", p.web.blocked, save, draw, p.web.allowed, "Always Allow"),
        row(icon("search"), h("div", { class: "grow" }, "Worrying Searches"), toggle(p.web.searchAlerts, set((v) => { p.web.searchAlerts = v; }))),
        row(icon("history"), h("div", { class: "grow" }, h("div", {}, "Keep History"), h("div", { class: "sub" }, "Websites, YouTube videos and searches")), toggle(p.web.history !== false, set((v) => { p.web.history = v; }))),
      ].filter(Boolean)),
      section("Messages", [
        row(icon("hand"), h("div", { class: "grow" }, "Message Warnings"), toggle(p.keyboard.warn !== false, set((v) => { p.keyboard.warn = v; }))),
        row(icon("triangle-alert"), h("div", { class: "grow" }, "Hurtful Message Alerts"), toggle(p.keyboard.alerts, set((v) => { p.keyboard.alerts = v; }))),
        row(icon("message-square"), h("div", { class: "grow" }, h("div", {}, "Include the Message"), h("div", { class: "sub" }, "Show it in the alert")), toggle(p.keyboard.shareText, set((v) => { p.keyboard.shareText = v; }))),
        row(icon("heart"), h("div", { class: "grow" }, h("div", {}, "Wellbeing Alerts"), h("div", { class: "sub" }, `If ${c.name} seems to be struggling`)), toggle(p.keyboard.wellbeing, set((v) => { p.keyboard.wellbeing = v; }))),
        row(icon("inbox"), h("div", { class: "grow" }, h("div", {}, "Incoming Messages"), h("div", { class: "sub" }, `Checks messages ${c.name} gets · Android`)), toggle(p.keyboard.incoming, set((v) => { p.keyboard.incoming = v; }))),
        row(icon("image"), h("div", { class: "grow" }, h("div", {}, "Photo Checks"), h("div", { class: "sub" }, `New pictures, checked on ${c.name}'s phone`)), toggle(p.keyboard.photos, set((v) => { p.keyboard.photos = v; }))),
      ]),
      section("Location", [
        row(icon("navigation"), h("div", { class: "grow" }, "Share Location"), toggle(p.location.enabled, set((v) => { p.location.enabled = v; draw(); }))),
        p.location.enabled ? (d.location
          ? linkRow(() => goMap({ childId: c.id }), icon("map"), h("div", { class: "grow" }, h("div", {}, "See on Map"),
            h("div", { class: "sub" }, `${d.location.deviceName || "Phone"} · ${ago(d.location.at)} · within ${Math.round(d.location.accuracy || 0)} m`)))
          : row(h("div", { class: "notice" }, `No location yet. ${c.name}'s phone will ask them to allow it.`))) : null,
        ...(p.location.enabled ? [
          linkRow(() => open(() => timelinePage(c, true)), icon("footprints"), h("div", { class: "grow" }, h("div", {}, "Location History"),
            h("div", { class: "sub" }, "Where they've been, the last 7 days"))),
          row(icon("map-pin"), h("div", { class: "grow" }, "Arrive & Leave Alerts"), toggle(p.location.placeAlerts, set((v) => { p.location.placeAlerts = v; }))),
          ...p.location.places.map((pl) => row(icon(/home/i.test(pl.name) ? "house" : "map-pin"),
            h("div", { class: "grow" }, h("div", {}, pl.name), h("div", { class: "sub" }, `Within ${pl.radius < 1000 ? pl.radius + " m" : pl.radius / 1000 + " km"}`)),
            mapLink(pl.lat, pl.lon, pl.name),
            h("button", { class: "btn small secondary", onclick: () => { p.location.places = p.location.places.filter((x) => x !== pl); save(); draw(); } }, "Remove"))),
          p.location.places.length < 20 ? buttonRow("Add Place", () => placeDialog(c, d.location, (pl) => { p.location.places.push(pl); save(); draw(); toast(`${pl.name} added`, "map-pin"); }), false, "plus") : null,
        ] : []),
      ].filter(Boolean)),
      section(`On ${c.name}'s Phone`, [
        row(icon("siren"), h("div", { class: "grow" }, "SOS Button"), toggle(p.phone?.sos !== false, set((v) => { p.phone = { ...p.phone, sos: v }; }))),
        row(icon("message-square"), h("div", { class: "grow" }, "Requests"), toggle(p.phone?.requests !== false, set((v) => { p.phone = { ...p.phone, requests: v }; }))),
        row(icon("lock"), h("div", { class: "grow" }, h("div", {}, "Uninstall Protection"), h("div", { class: "sub" }, "Android")),
          toggle(p.phone?.uninstallProtection !== false, set((v) => { p.phone = { ...p.phone, uninstallProtection: v }; }))),
      ]),
      section(null, [linkRow(() => open(() => alertsPage(id)), icon("bell"), h("div", { class: "grow" }, "Alerts"),
        h("div", { class: "value" }, String(state.alerts.filter((a) => a.childId === id && a.level !== "info").length)))]),
      hasIPhone ? section("Limits on iPhone", [row(h("div", { class: "notice" },
        "On your iPhone: Settings › Screen Time › ", c.name, ". Set Downtime, App Limits and Always Allowed, and in Content & Privacy Restrictions limit adult websites. You're told if ", c.name, " stops using ReThink Keyboard. ",
        h("a", { href: "https://support.apple.com/108806", target: "_blank", rel: "noopener noreferrer" }, "Apple's guide")))]) : null,
      section(null, [buttonRow(`Remove ${c.name}`, attempt(`Couldn't Remove ${c.name}`, async () => {
        if (await confirmDestructive(`Remove ${c.name}?`, "This unlinks their phones and deletes their alerts, screen time and locations.", "Remove")) { await api("DELETE", `/v1/children/${id}`); close(); toast(`${c.name} was removed`, "trash-2"); }
      }), true)]))));
  };
  draw();
  risen = true;
}

/** Locks or unlocks an Android phone. It changes where it is: its lock opens or closes and its words lift over. */
function lockButton(dev) {
  const mark = h("span", { class: "mark" }, glyph(dev.locked ? "lock-open" : "lock", 15, 2.3)), words = h("span", {}, dev.locked ? "Unlock" : "Lock");
  const b = h("button", { class: "btn small secondary with-icon", onclick: attempt("Couldn't Lock or Unlock the Phone", async () => {
    b.disabled = true;
    try { await api("POST", `/v1/devices/${dev.id}/lock`, { locked: !dev.locked }); } finally { b.disabled = false; }
    dev.locked = !dev.locked;
    swapIcon(mark, dev.locked ? "lock-open" : "lock", 15, 2.3);
    swapText(words, dev.locked ? "Unlock" : "Lock");
    toast(dev.locked ? `${dev.name} is locked` : `${dev.name} is unlocked`, dev.locked ? "lock" : "lock-open");
  }) }, mark, words);
  return b;
}

function scheduleSection(title, symbol, s, save, draw) {
  const time = (key) => ruler(times(s[key]), s[key], (t) => { s[key] = t; save(); }, { say: clock, mark: hour, gap: 12 });
  // Under the "Limits" heading the daily limits section has, without one of its own.
  return section(null, [
    row(icon(symbol), h("div", { class: "grow" }, title), toggle(s.enabled, (v) => { s.enabled = v; save(); draw(); })),
    ...(s.enabled ? [
      row(h("div", { class: "grow" }, "From"), time("start")),
      row(h("div", { class: "grow" }, "To"), time("end")),
      row(h("div", { class: "days" }, DAYS.map((d, i) => h("button", {
        class: s.days.includes(i) ? "on" : "", title: d, "aria-pressed": String(s.days.includes(i)),
        // Flipped where it is rather than drawing the page again, so its colour fades over and it springs back.
        onclick: (e) => {
          const b = e.currentTarget, on = !s.days.includes(i);
          s.days = on ? [...s.days, i].sort() : s.days.filter((x) => x !== i);
          save();
          b.classList.toggle("on", on);
          b.setAttribute("aria-pressed", String(on));
          if (!reduceMotion.matches) b.animate([{ transform: "scale(.88)" }, { transform: "scale(1.06)", offset: .55 }, { transform: "scale(1)" }], { duration: 380, easing: "ease-out" });
        },
      }, d.slice(0, 1))))),
    ] : []),
  ]);
}

/**
 * A list of websites (Always Allow or Never Allow) with a box to add one: typed or pasted as an address
 * (https://www.example.com/page works too), added with Add or Return. One that can't be added says why, under
 * the box. [other] is the opposite list: a website can only be on one, so adding it here takes it off there.
 */
function hostRow(label, list, save, draw, other, otherLabel) {
  const note = h("div", { class: "field-note", role: "status", "aria-live": "polite" });
  const input = h("input", {
    type: "text", placeholder: "Add a website, like example.com", autocapitalize: "none", autocomplete: "off", spellcheck: "false", inputmode: "url",
    "aria-label": `Add a website to ${label}`, onkeydown: (e) => { if (e.key === "Enter") { e.preventDefault(); add(); } },
    oninput: () => { note.textContent = ""; input.removeAttribute("aria-invalid"); },
  });
  const fail = (text) => { note.textContent = text; input.setAttribute("aria-invalid", "true"); input.focus(); };
  const add = () => {
    const typed = input.value.trim();
    if (!typed) return fail("Type a website first, like example.com.");
    let host = "";
    try { host = new URL(/^[a-z][a-z0-9+.-]*:\/\//i.test(typed) ? typed : "http://" + typed).hostname.toLowerCase(); } catch { /* not an address */ }
    host = host.replace(/^www\./, "").replace(/\.$/, "");
    if (!host || !/^[a-z0-9.-]+$/.test(host) || !host.includes(".") || host.startsWith(".") || host.includes("..")) {
      return fail(`“${typed}” isn't a website address. Type the whole name, like ${/^[a-z0-9-]+$/i.test(typed) ? typed.toLowerCase() + ".com" : "example.com"}.`);
    }
    if (list.includes(host)) return fail(`${host} is already on this list.`);
    const moved = other?.includes(host);
    if (moved) other.splice(other.indexOf(host), 1);
    list.push(host);
    save();
    draw();
    toast(moved ? `${host} moved from ${otherLabel}` : `${host} added`, "globe");
  };
  return h("div", { class: "row", style: "display:block" },
    h("div", { class: "notice", style: "margin-bottom:6px" }, label),
    list.map((host) => h("div", { style: "display:flex;align-items:center;gap:8px;padding:4px 0" }, h("div", { class: "grow" }, host),
      h("button", { class: "btn small secondary", type: "button", onclick: () => { list.splice(list.indexOf(host), 1); save(); draw(); } }, "Remove"))),
    h("div", { style: "display:flex;gap:8px;margin-top:6px" }, input, h("button", { class: "btn small", type: "button", onclick: add }, "Add")),
    note);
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
      ruleOf(a.package) === "limit" ? ruler(steps(5, 300, 5, p.apps.limits[a.package]), p.apps.limits[a.package],
        (m) => setRule(a.package, "limit", m), { say: minutes, mark: (m) => (m % 30 ? null : short(m)) }) : null,
      picker([["normal", "Allowed"], ["limit", "Time limit"], ["blocked", "Blocked"], ["always", "Always allowed"]], ruleOf(a.package),
        (v) => setRule(a.package, v)))),
    )
      : section(null, [row(h("div", { class: "notice" }, "Apps show here once an Android phone is linked."))]));
  draw();
}

function categoryPage(child, p, apps, save) {
  const back = () => open(() => childPage(child.id));
  const lim = p.apps.categoryLimits;
  const draw = () => show(nav("", back), h("h1", { class: "large" }, "Category Limits"),
    section(null, CATEGORIES.map(([cat, name]) => {
      const inIt = apps.filter((a) => a.category === cat).map((a) => a.name);
      return row(h("div", { class: "grow" }, h("div", {}, name),
        h("div", { class: "sub" }, inIt.length ? inIt.slice(0, 3).join(", ") + (inIt.length > 3 ? ` and ${inIt.length - 3} more` : "") : "No apps yet")),
      ruler(steps(15, 600, 15, lim[cat]), lim[cat] ?? null, (m) => { if (m == null) delete lim[cat]; else lim[cat] = m; save(); },
        { say: minutes, mark: (m) => (m % 60 ? null : short(m)), none: "No limit", start: 60, gap: 12 }));
    })));
  draw();
}

/** Adding a place: its name, how big it is, and where it is (where the child or the parent is now). */
function placeDialog(child, last, add) {
  const err = errorBox();
  const name = h("input", { type: "text", placeholder: "Name, like Home or School", maxlength: 40 });
  let radius = 150, where = last ? "child" : "me";
  const dlg = h("dialog", { oncancel: (e) => { e.preventDefault(); dismiss(dlg); } }, h("form", {
    class: "inner",
    onsubmit: async (e) => {
      e.preventDefault();
      try {
        if (!name.value.trim()) throw new Error("Give the place a name.");
        let lat, lon;
        if (where === "child") ({ lat, lon } = last);
        else {
          const pos = await new Promise((ok, no) => navigator.geolocation
            ? navigator.geolocation.getCurrentPosition(ok, () => no(new Error("This browser couldn't find where you are. Allow location for this site, or use where " + child.name + " is.")), { enableHighAccuracy: true, timeout: 15000 })
            : no(new Error("This browser can't find where you are.")));
          ({ latitude: lat, longitude: lon } = pos.coords);
        }
        add({ id: "p" + Math.random().toString(36).slice(2, 10), name: name.value.trim(), lat, lon, radius });
        dismiss(dlg);
      } catch (e2) { showError(err, e2); }
    },
  }, h("h1", { class: "large", style: "font-size:28px" }, "Add Place"),
  h("p", { class: "notice" }, `You'll be told when ${child.name} arrives or leaves.`),
  section(null, [row(name),
    row(h("div", { class: "grow" }, "Where"), picker([...(last ? [["child", `Where ${child.name} is now`]] : []), ["me", "Where I am now"]], where, (v) => { where = v; })),
    row(h("div", { class: "grow" }, "Size"), picker([[100, "100 m"], [150, "150 m"], [250, "250 m"], [500, "500 m"], [1000, "1 km"]], radius, (v) => { radius = v; }))]),
  err,
  h("div", { class: "buttons" }, h("button", { class: "btn secondary", type: "button", onclick: () => dismiss(dlg) }, "Cancel"),
    h("button", { class: "btn", type: "submit" }, "Add"))));
  document.body.append(dlg);
  dlg.showModal();
  name.focus();
}

/** How the alerts list is shown: which ones, which type, and newest or oldest first. Kept while the site is open. */
const alertView = { show: "all", type: null, oldest: false, child: null };

/** One alert in a list: the app and child, what it's about, where, and the start of the message. Opens its page. */
function alertRow(a, onOpen, { ago: relative } = {}) {
  const t = alertType(a), at = alertTime(a);
  const r = linkRow(onOpen, alertMark(a),
    h("div", { class: "grow" },
      h("div", { class: "alert-top" }, h("strong", { class: a.level === "sos" ? "sos-title" : null }, t.title),
        h("span", { class: "notice" }, relative ? ago(at) : new Date(at).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })),
        a.saved ? h("span", { class: "saved-mark", title: "Saved", "aria-label": "Saved" }, glyph("bookmark", 14, 2.2)) : null),
      h("div", { class: "sub" }, [a.childName, alertWhere(a)].filter(Boolean).join(" · ")),
      a.message ? h("div", { class: "clamp preview" }, a.kind === "photo" ? "A picture that may show nudity" : a.message) : null));
  r.classList.add("alert-row");
  r.dataset.alert = a.id; // live updates (arrived()) slide new ones in
  if (!a.seen) { r.classList.add("unread"); r.setAttribute("aria-label", `New: ${t.title}, ${alertWhere(a)}`); }
  return r;
}

/**
 * A page drawn again in place: buttons marked data-shade (filter chips, Yes and No, Save) that look different
 * afterwards shade over from how they looked, rather than jumping to it.
 */
function shaded(draw) {
  const look = (c) => { const cs = getComputedStyle(c); return { backgroundColor: cs.backgroundColor, color: cs.color, borderColor: cs.borderColor }; };
  const was = new Map([...$app.querySelectorAll("[data-shade]")].map((c) => [c.dataset.shade, look(c)]));
  draw();
  if (reduceMotion.matches || !$app.animate) return;
  for (const c of $app.querySelectorAll("[data-shade]")) {
    const before = was.get(c.dataset.shade), after = look(c);
    if (before && (before.backgroundColor !== after.backgroundColor || before.color !== after.color)) c.animate([before, after], { duration: 240, easing: "ease-out" });
  }
}

/**
 * Alerts drawn again for a new filter: the chips stay as they were scrolled, the ones that changed shade over to
 * their new look, and the alerts shown fade up into place, one group after another.
 */
function refilter(draw) {
  const chipsOf = () => $app.querySelector(".alerts-page .chips");
  const left = chipsOf()?.scrollLeft ?? 0;
  shaded(draw);
  const now = chipsOf();
  if (now) now.scrollLeft = left;
  if (reduceMotion.matches || !$app.animate) return;
  const groups = [...$app.querySelectorAll(".alerts-page > .section")];
  groups.forEach((g, i) => g.animate([{ opacity: 0, transform: "translateY(10px)" }, { opacity: 1, transform: "none" }],
    { duration: 300, delay: Math.min(i, 6) * 45, easing: "cubic-bezier(.2, .8, .2, 1)", fill: "backwards" }));
}

function alertsPage(childId) {
  const v = alertView;
  const kids = childId ? [] : (state.family?.children ?? []).filter((k) => state.alerts.some((a) => a.childId === k.id));
  if (v.child && !kids.some((k) => k.id === v.child)) v.child = null;
  const mine = state.alerts.filter((a) => (childId ? a.childId === childId : !v.child || a.childId === v.child));
  const unread = mine.filter((a) => !a.seen).length;
  const types = Object.keys(ALERT_TYPES).filter((k) => mine.some((a) => a.category === k));
  if (v.type && !types.includes(v.type)) v.type = null;
  const list = mine.filter((a) => (v.show === "unread" ? !a.seen || a.id === v.justRead : v.show === "saved" ? a.saved : true) && (!v.type || a.category === v.type))
    .sort((a, b) => (v.oldest ? alertTime(a) - alertTime(b) : alertTime(b) - alertTime(a)));
  const redraw = () => refilter(() => { move = null; if (childId) alertsPage(childId); else render(); });
  const back = childId ? () => open(() => alertsPage(childId)) : () => close();
  const openAlert = (a) => open(() => alertPage(a.id, list.map((x) => x.id), back));

  const groups = [];
  for (const a of list) {
    const d = new Date(alertTime(a));
    const yesterday = new Date(); yesterday.setDate(yesterday.getDate() - 1);
    const label = d.toDateString() === new Date().toDateString() ? "Today" : d.toDateString() === yesterday.toDateString() ? "Yesterday"
      : d.toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric", year: d.getFullYear() === new Date().getFullYear() ? undefined : "numeric" });
    if (groups.at(-1)?.label === label) groups.at(-1).items.push(a); else groups.push({ label, items: [a] });
  }
  const chip = (key, label, on, onclick, mark) => h("button", { type: "button", class: "chip" + (on ? " on" : ""), "aria-pressed": String(!!on), "data-shade": key, onclick }, mark ? glyph(mark, 16, 2.2) : null, label);
  const chips = mine.length ? h("div", { class: "chips", role: "toolbar", "aria-label": "Show" },
    chip("all", "All", v.show === "all" && !v.type, () => { v.show = "all"; v.type = null; redraw(); }),
    chip("unread", unread ? `Unread ${unread}` : "Unread", v.show === "unread", () => { v.show = v.show === "unread" ? "all" : "unread"; v.justRead = null; redraw(); }),
    chip("saved", "Saved", v.show === "saved", () => { v.show = v.show === "saved" ? "all" : "saved"; redraw(); }, "bookmark"),
    types.length > 1 ? types.map((k) => chip("type-" + k, ALERT_TYPES[k].title, v.type === k, () => { v.type = v.type === k ? null : k; redraw(); }, ALERT_TYPES[k].icon)) : null,
    chip("order", v.oldest ? "Oldest First" : "Newest First", false, () => { v.oldest = !v.oldest; redraw(); }, "arrow-up-down")) : null;
  const empty = !mine.length ? "Alerts about hurtful messages, searches, SOS and places show up here."
    : v.show === "unread" ? "No new alerts." : v.show === "saved" ? "Alerts you save show up here." : "No alerts like this.";
  const loading = !state.family && !state.loadError;
  const page = h("div", { class: childId ? "alerts-page" : "top alerts-page" }, childId ? nav("", () => open(() => childPage(childId))) : null,
    h("div", { class: "title-row" + (!loading && kids.length > 1 ? " with-who" : "") }, h("h1", { class: "large" }, "Alerts"),
      // Whose alerts, when more than one child has some: their picture, which opens a menu of everyone.
      !loading && kids.length > 1 ? whoPicker(kids, v.child, (id) => {
        v.child = id;
        redraw();
        const now = $app.querySelector(".alerts-page .who-pick .avatar");
        if (now && !still()) now.animate([{ opacity: 0, transform: "scale(.6)", filter: "blur(3px)" }, { opacity: 1, transform: "none", filter: "blur(0)" }],
          { duration: 380, easing: "cubic-bezier(.34, 1.56, .64, 1)" });
      }) : null),
    loading ? h("div", { class: "skeleton", role: "status", "aria-label": "Loading" },
      h("div", { class: "chips" }, [56, 78, 70, 92].map((w, k) => h("i", { class: "bone chip-bone", style: `--i:${k};width:${w}px` }))),
      boneSection(4, 4, "alert")) : null,
    loading ? null : chips,
    loading ? null : list.length ? groups.map((g) => section(g.label, g.items.map((a) => alertRow(a, () => openAlert(a)))))
      : section(null, [row(h("div", { class: "notice" }, empty))]));
  if (childId) { show(page); return; }
  return page;
}

/** Shows the words that were caught in the message, picked out, as Bark does. Built from text, never HTML. */
function marked(message, reason) {
  const words = (reason || "").trim();
  const at = words.length >= 3 ? message.toLowerCase().indexOf(words.toLowerCase()) : -1;
  if (at < 0) return [message];
  return [message.slice(0, at), h("mark", {}, message.slice(at, at + words.length)), message.slice(at + words.length)];
}

/**
 * One alert's own page: what it's about, which child, which app, who it was to or from, when, the message, where
 * on the map, what a parent can do, and whether it helped. Opening it marks it read. [ids] is the list it was
 * opened from, for Next.
 */
function alertPage(id, ids, back) {
  const a = state.alerts.find((x) => x.id === id);
  if (!a) { back(); return; }
  if (!a.seen) {
    a.seen = true;
    alertView.justRead = a.id; // it stays in the Unread list until that's drawn afresh
    api("PATCH", `/v1/alerts/${a.id}`, { seen: true }).catch(() => { a.seen = false; });
  }
  const t = alertType(a), at = new Date(alertTime(a)), way = alertWay(a);
  const redraw = () => shaded(() => { move = null; alertPage(id, ids, back); });
  // Saved and Yes/No change on the page at once and are saved quietly; only if saving fails is the page put back.
  const quietly = (body) => attempt("Couldn't Save That", async () => {
    try { Object.assign(a, (await api("PATCH", `/v1/alerts/${a.id}`, body)).alert); } catch (e) { redraw(); throw e; }
  })();
  const tool = (name, label, onclick, on) => h("button", { type: "button", class: "action icon-action" + (on ? " on" : ""), title: label, "aria-label": label, "aria-pressed": on == null ? null : String(on), "data-shade": "tool-" + name, onclick }, glyph(name, 18, 2.1));
  // Yes or No turns black straight away (a quick fade), the words under them change over, then the answer is saved.
  const helpfulNote = (pick) => pick == null ? "It helps ReThink tell you about the right things." : "Thanks for letting us know.";
  const answer = (yes) => (e) => {
    const pick = a.helpful === yes ? null : yes;
    a.helpful = pick;
    for (const b of e.currentTarget.parentElement.children) {
      const on = pick !== null && (b.dataset.shade === "yes") === pick;
      b.classList.toggle("picked", on);
      b.setAttribute("aria-pressed", String(on));
    }
    const note = e.currentTarget.closest(".section")?.querySelector(".footer");
    if (note) swapText(note, helpfulNote(pick));
    quietly({ helpful: pick });
  };
  // The bookmark fills (or empties) with a little press-and-spring, then it's saved.
  const toggleSaved = (e) => {
    const on = !a.saved;
    a.saved = on;
    // Both of its Save buttons (the top row's, and the heading's in ReThink for Computers), whichever was used.
    for (const b of e.currentTarget.closest(".alert-page")?.querySelectorAll('[data-shade="tool-bookmark"]') ?? [e.currentTarget]) {
      b.classList.toggle("on", on);
      b.title = on ? "Saved" : "Save";
      b.setAttribute("aria-label", b.title);
      b.setAttribute("aria-pressed", String(on));
    }
    const b = e.currentTarget;
    if (!still()) b.querySelector("svg")?.animate([{ transform: "scale(1)" }, { transform: "scale(.78)", offset: .28 },
      { transform: "scale(1.2)", offset: .62 }, { transform: "scale(1)" }], { duration: 440, easing: "ease-out" });
    // Saved ones go after 30 days like the rest (KEEP.alerts on the server), so it says so where it matters.
    if (on) toast("Saved for 30 days. To keep it longer, use Share.", "bookmark");
    quietly({ saved: on });
  };
  const nextId = ids[ids.indexOf(id) + 1];
  const tips = alertTips(a);
  const date = at.toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric", year: at.getFullYear() === new Date().getFullYear() ? undefined : "numeric" });
  const time = at.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  const facts = [
    a.childName ? ["Child", a.childName] : null,
    a.appName ? ["App", a.appName] : null,
    a.recipient && way !== "search" ? [way === "received" ? "From" : "To", a.recipient] : null,
    ["When", `${date} at ${time}`],
    a.deviceName ? ["Phone", a.deviceName] : null,
  ].filter(Boolean);
  const messageHead = a.kind === "photo" ? "Picture" : way === "search" ? "What They Searched For" : way === "received" ? "Message They Got" : way === "event" ? "What Happened" : "Message They Sent";
  const messageFoot = a.level === "alert" && way === "sent" && a.kind !== "photo" ? "They were warned it may be hurtful, and sent it anyway."
    : a.level === "wellbeing" ? "This can be a sign they're struggling." : null;
  // Save, Share and Delete: at the top, or (in ReThink for Computers, beside the sidebar, where the window's own
  // buttons are at the top) beside the heading.
  const tools = () => h("div", { class: "nav-tools" },
    tool("bookmark", a.saved ? "Saved" : "Save", toggleSaved, a.saved),
    tool("share", "Share", () => shareAlert(a)),
    tool("trash", "Delete", () => deleteAlert(a, back)));
  show(h("div", { class: "alert-page" },
    nav("", back, tools()),
    h("div", { class: "alert-head" }, alertMark(a, 64),
      h("div", { class: "grow" }, h("h1", { class: "large" + (a.level === "sos" ? " sos-title" : "") }, t.title),
        h("div", { class: "sub" }, [a.childName, alertWhere(a)].filter(Boolean).join(" · "))),
      h("div", { class: "head-tools" }, tools())),
    a.message ? section(messageHead, [h("div", { class: "row message-row" },
      h("div", { class: "bubble " + (way === "received" || way === "event" ? "them" : way === "search" ? "search" : "me") },
        way === "search" ? glyph("search", 16, 2.2) : null,
        a.kind === "photo" ? h("span", {}, "The picture stayed on their phone. ReThink checked it there, and only tells you it may show nudity.") : h("span", {}, ...marked(a.message, a.reason))))],
    messageFoot) : null,
    section("Details", facts.map(([k, val]) => row(h("div", { class: "grow" }, k), h("div", { class: "value" }, val)))),
    a.lat != null ? section(null, [linkRow(() => goMap({ pin: { lat: a.lat, lon: a.lon, title: a.childName ? `${a.childName}: ${t.title}` : t.title, at: alertTime(a), sos: a.level === "sos" } }),
      icon("map-pin"), h("div", { class: "grow" }, "Show on Map"))]) : null,
    tips.length ? section("What You Can Do", tips.map((tip, i) => row(h("div", { class: "tip-number" }, String(i + 1)), h("div", { class: "grow" }, tip)))) : null,
    section("Was This Alert Right?", [h("div", { class: "row helpful" },
      h("button", { type: "button", class: "btn secondary" + (a.helpful === true ? " picked" : ""), "aria-pressed": String(a.helpful === true), "data-shade": "yes", onclick: answer(true) }, glyph("thumbs-up", 18, 2.1), "Yes"),
      h("button", { type: "button", class: "btn secondary" + (a.helpful === false ? " picked" : ""), "aria-pressed": String(a.helpful === false), "data-shade": "no", onclick: answer(false) }, glyph("thumbs-down", 18, 2.1), "No"))],
    helpfulNote(a.helpful)),
    nextId != null && state.alerts.some((x) => x.id === nextId) ? h("div", { class: "buttons next-alert" },
      h("button", { type: "button", class: "btn secondary", onclick: () => { move = "push"; state.view = () => alertPage(nextId, ids, back); state.view(); window.scrollTo(0, 0); } }, "Next Alert", glyph("chevron-right", 18, 2.2))) : null));
}

/** Shares an alert (to another parent, or the school), with the phone's or computer's own share sheet. */
async function shareAlert(a) {
  const at = new Date(alertTime(a));
  const text = [`ReThink alert: ${alertType(a).title}`, [a.childName, alertWhere(a)].filter(Boolean).join(" · "),
    `${at.toLocaleDateString()} ${at.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })}`,
    a.message && a.kind !== "photo" ? `"${a.message}"` : null].filter(Boolean).join("\n");
  if (navigator.share) { try { await navigator.share({ title: "ReThink Alert", text }); } catch { /* closed */ } return; }
  try { await navigator.clipboard.writeText(text); toast("Copied", "check"); } catch { tell("Couldn't Copy the Alert", "Your browser didn't allow it."); }
}

const THEME_ICON = { light: "sun", dark: "moon", system: "monitor" };

/** Turns one of the parent's emails on or off (Settings › Emails). */
const emailSetting = (key) => attempt("Couldn't Change Your Emails", async (on) => {
  const r = await api("PATCH", "/v1/me", { [key]: on });
  if (state.family) state.family.me = { ...state.family.me, ...r.me };
});

/** The seven days kept, as chips: Today, Yesterday, then the weekday. */
function dayChips(chosen, pick) {
  const out = [];
  for (let i = 0; i < 7; i++) {
    const d = new Date(Date.now() - i * 86_400_000);
    const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
    const label = i === 0 ? "Today" : i === 1 ? "Yesterday" : DAYS[d.getDay()];
    out.push(h("button", { type: "button", class: "chip" + (key === chosen ? " on" : ""), "aria-pressed": String(key === chosen), onclick: () => pick(key) }, label));
  }
  return h("div", { class: "chips" }, out);
}
const hm = (at) => new Date(at).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });

/** A history item's picture: the app's icon if the family has it, or a symbol for the kind. */
function activityMark(item, symbol) {
  const tile = h("div", { class: "app-tile small" }, glyph(symbol, 18, 2.1));
  if (item.appPackage) {
    const put = (src) => { tile.replaceChildren(h("img", { src, alt: "" })); tile.classList.add("has-icon"); };
    if (iconReady.has(item.appPackage)) put(iconReady.get(item.appPackage));
    else iconUrl(item.appPackage).then((u) => u && put(u));
  }
  return tile;
}
const ACTIVITY = { site: ["globe", "Websites"], video: ["tv", "Videos"], search: ["search", "Searches"] };
function activityRow(item, time) {
  const [symbol] = ACTIVITY[item.kind] || ["globe"];
  const title = item.kind === "search" ? `“${item.title}”` : item.title;
  const sub = [item.detail, item.appName].filter(Boolean).join(" · ");
  return row(activityMark(item, symbol), h("div", { class: "grow" }, h("div", { class: "clip" }, title), sub ? h("div", { class: "sub clip" }, sub) : null),
    h("span", { class: "notice" }, time));
}

/** A day's rows under Morning, Afternoon and Evening, by when each happened. */
function partsOfDay(items, rows) {
  const part = (at) => { const hr = new Date(at).getHours(); return hr < 12 ? "Morning" : hr < 17 ? "Afternoon" : "Evening"; };
  const out = [];
  items.forEach((it, k) => {
    const label = part(it.at);
    if (!out.length || out.at(-1).label !== label) out.push({ label, rows: [] });
    out.at(-1).rows.push(rows[k]);
  });
  return out.map((g) => section(g.label, g.rows));
}

/** Web & YouTube History: what the child opened on Android, newest first, a day at a time. */
function historyPage(c, kind = "site") {
  const back = () => open(() => childPage(c.id));
  let items = [], more = false, loading = true;
  const draw = () => {
    const groups = [];
    for (const it of items) {
      const d = new Date(it.at), label = d.toDateString() === new Date().toDateString() ? "Today"
        : d.toDateString() === new Date(Date.now() - 86_400_000).toDateString() ? "Yesterday" : d.toLocaleDateString([], { weekday: "long", day: "numeric", month: "long" });
      if (!groups.length || groups.at(-1).label !== label) groups.push({ label, items: [] });
      groups.at(-1).items.push(it);
    }
    show(nav("", back), h("h1", { class: "large" }, "History"),
      h("div", { class: "chips" }, Object.entries(ACTIVITY).map(([k, [symbol, label]]) => h("button", { type: "button", class: "chip" + (k === kind ? " on" : ""),
        "aria-pressed": String(k === kind), onclick: () => { if (k !== kind) historyPage(c, k); } }, glyph(symbol, 16, 2.2), label))),
      loading ? h("div", { class: "skeleton", role: "status", "aria-label": "Loading" }, boneSection(5, 0, "activity"))
        : groups.length ? groups.map((g) => section(g.label, g.items.map((it) => activityRow(it, hm(it.at)))))
        : section(null, [row(h("div", { class: "notice" }, `No ${ACTIVITY[kind][1].toLowerCase()} yet. They show here from ${c.name}'s Android phone, for 30 days.`))]),
      more ? section(null, [buttonRow("Show More", attempt("Couldn't Load More", async () => {
        const r = await api("GET", `/v1/children/${c.id}/activity?kind=${kind}&before=${items.at(-1).at}`);
        items = items.concat(r.items); more = r.more; draw();
      }), false, "history")]) : null);
  };
  draw();
  api("GET", `/v1/children/${c.id}/activity?kind=${kind}`).then((r) => { items = r.items; more = r.more; loading = false; draw(); })
    .catch((e) => { loading = false; draw(); toast(e.message || "Couldn't load the history"); });
}

/**
 * Timeline: a child's day in order: where they were, websites, videos, searches, alerts and what they asked for.
 * With [placesOnly], Location History: only where they were.
 */
function timelinePage(c, placesOnly = false, day = null) {
  const back = () => open(() => childPage(c.id));
  let data = null;
  const title = placesOnly ? "Location History" : "Timeline";
  const draw = () => {
    const items = (data?.items || []).filter((i) => !placesOnly || i.type === "place");
    const rows = items.map((i) => {
      if (i.type === "alert") return alertRow({ ...i.alert, childName: c.name, childPhoto: c.photo }, () => open(() => alertPage(i.alert.id, [i.alert.id], () => timelinePage(c, placesOnly, data.day))));
      if (i.type === "place") return row(icon(i.place ? "map-pin" : "navigation"),
        h("div", { class: "grow" }, h("div", {}, i.place ? `At ${i.place}` : "Somewhere else"),
          h("div", { class: "sub" }, i.until > i.at + 60_000 ? `${hm(i.at)} – ${hm(i.until)}` : hm(i.at))),
        mapLink(i.lat, i.lon, i.place || c.name, i.at));
      if (i.type === "request") {
        const r = i.request, d = r.detail || {};
        const what = r.kind === "time" ? `More time${d.minutes ? ` (${minutes(d.minutes)})` : ""}` : r.kind === "app" ? (d.name || d.package || "An app") : (d.host || "A website");
        return row(icon("message-square"), h("div", { class: "grow" }, h("div", {}, `Asked for ${what}`),
          h("div", { class: "sub" }, r.status === "approved" ? "You said yes" : r.status === "denied" ? "You said no" : "Waiting for you")), h("span", { class: "notice" }, hm(i.at)));
      }
      return activityRow(i, hm(i.at));
    });
    show(nav("", back), h("h1", { class: "large" }, title), dayChips(data?.day ?? day, (k) => timelinePage(c, placesOnly, k)),
      !data ? h("div", { class: "skeleton", role: "status", "aria-label": "Loading" }, boneSection(5, 0, "activity"))
        : rows.length ? partsOfDay(items, rows)
        : section(null, [row(h("div", { class: "notice" }, placesOnly
          ? (c.policy?.location?.enabled === false ? `Turn on Share Location to see where ${c.name} has been.` : `No places on this day. Location is kept for 7 days.`)
          : "Nothing on this day yet."))]));
  };
  draw();
  api("GET", `/v1/children/${c.id}/timeline${day ? `?day=${day}` : ""}`).then((r) => { data = r; draw(); })
    .catch((e) => { data = { items: [], day }; draw(); toast(e.message || "Couldn't load the day"); });
}

const ROUTINE_ICONS = [["book", "book-open"], ["fork.knife", "utensils"], ["moon", "moon"], ["figure.run", "footprints"], ["house", "house"], ["car", "car"], ["music.note", "music"], ["star", "star"]];
const routineGlyph = (r) => (ROUTINE_ICONS.find(([k]) => k === r.icon) || ROUTINE_ICONS.at(-1))[1];
/** What a routine blocks, in words. */
const routineBlocks = (r) => (r.block?.length ? r.block.map((k) => (CATEGORIES.find(([c]) => c === k) || [k, k])[1]).join(", ") : "All apps but Always Allowed");
const routineWhen = (r) => `${clock(r.start)} to ${clock(r.end)}${r.days.length === 7 ? ", every day" : r.days.length ? ", " + r.days.map((d) => DAYS[d].slice(0, 3)).join(" ") : ""}`;

/** Routines: the parent's own times (homework, dinner), each blocking chosen kinds of apps, or everything. */
function routinesPage(c, p, save) {
  const back = () => open(() => childPage(c.id));
  p.screenTime.routines = p.screenTime.routines || [];
  const list = p.screenTime.routines;
  show(nav("", back), h("h1", { class: "large" }, "Routines"),
    list.length ? section(null, list.map((r, i) => linkRow(() => open(() => routinePage(c, p, save, i)), icon(routineGlyph(r)),
      h("div", { class: "grow" }, h("div", {}, r.name), h("div", { class: "sub" }, routineWhen(r)), h("div", { class: "sub" }, routineBlocks(r))),
      // Its switch turns it on or off where it is, without opening it.
      h("span", { onclick: (e) => e.stopPropagation(), onkeydown: (e) => e.stopPropagation() }, toggle(r.enabled, (v) => { r.enabled = v; save(); }))))) : null,
    section(null, [buttonRow("Add Routine", () => {
      list.push({ id: "r" + Date.now().toString(36), name: "Homework", icon: "book", enabled: true, start: "16:00", end: "18:00", days: [1, 2, 3, 4, 5], block: ["game", "social", "video"] });
      open(() => routinePage(c, p, save, list.length - 1, true));
    }, false, "plus")], `During a routine, ${c.name}'s Android phone blocks the apps it's set to. Always Allowed apps still work. An iPhone can't block apps yet.`));
}

/** One icon chosen from a row of them: the old one fades back as the new one fills in, its symbol springing up. */
function pickIcon(chip, done) {
  for (const b of chip.parentElement.children) {
    b.classList.toggle("on", b === chip);
    b.setAttribute("aria-pressed", String(b === chip));
  }
  if (!still()) chip.querySelector("svg")?.animate([{ transform: "scale(.7)" }, { transform: "scale(1.15)", offset: .55 }, { transform: "scale(1)" }],
    { duration: 380, easing: "ease-out" });
  done();
}

function routinePage(c, p, save, i, isNew = false) {
  const r = p.screenTime.routines[i];
  const back = () => open(() => routinesPage(c, p, save));
  const name = h("input", { type: "text", value: r.name, maxlength: 40, "aria-label": "Name", placeholder: "Name, like Homework",
    oninput: () => { r.name = name.value; }, onchange: () => { if (name.value.trim()) save(); } });
  const time = (key) => ruler(times(r[key]), r[key], (t) => { r[key] = t; save(); }, { say: clock, mark: hour, gap: 12 });
  const done = () => h("button", { class: "action", type: "button", onclick: () => { save(); back(); } }, "Done");
  // (Done is beside the title instead in ReThink for Computers, beside the sidebar: the window's buttons are at the top.)
  const draw = () => show(nav("", () => { if (!r.name.trim()) r.name = "Routine"; save(); back(); }, h("div", { class: "nav-tools" }, done())),
    h("div", { class: "title-row" }, h("h1", { class: "large" }, isNew ? "New Routine" : r.name || "Routine"), h("div", { class: "head-tools" }, done())),
    section(null, [row(name),
      row(h("div", { class: "chips icons" }, ROUTINE_ICONS.map(([k, g]) => h("button", { type: "button", class: "chip" + (r.icon === k ? " on" : ""), "aria-label": k, "aria-pressed": String(r.icon === k),
        onclick: (e) => pickIcon(e.currentTarget, () => { r.icon = k; save(); }) }, glyph(g, 22, 2.1)))))]),
    section("When", [
      row(h("div", { class: "grow" }, "From"), time("start")),
      row(h("div", { class: "grow" }, "To"), time("end")),
      row(h("div", { class: "days" }, DAYS.map((d, k) => h("button", { class: r.days.includes(k) ? "on" : "", title: d, "aria-pressed": String(r.days.includes(k)),
        onclick: () => { r.days = r.days.includes(k) ? r.days.filter((x) => x !== k) : [...r.days, k].sort(); save(); draw(); } }, d.slice(0, 1))))),
    ]),
    section("Block", [
      row(icon("ban"), h("div", { class: "grow" }, h("div", {}, "All Apps"), h("div", { class: "sub" }, "Except Always Allowed")),
        toggle(!r.block.length, (v) => { r.block = v ? [] : ["game", "social", "video"]; save(); draw(); })),
      ...(r.block.length ? CATEGORIES.map(([k, label]) => row(h("div", { class: "grow" }, label),
        toggle(r.block.includes(k), (v) => { r.block = v ? [...r.block, k] : r.block.filter((x) => x !== k); if (!r.block.length) r.block = [k]; save(); }))) : []),
    ]),
    section(null, [buttonRow("Delete Routine", () => { p.screenTime.routines.splice(i, 1); save(); back(); }, true)]));
  draw();
}

function settingsPage() {
  const f = state.family;
  const err = errorBox();
  const inviteBox = h("div", { class: "row", hidden: true, style: "display:block" });
  const themeIcon = icon(THEME_ICON[window.theme.get()] || "moon"); // its icon changes with the theme chosen
  return h("div", { class: "top" }, h("h1", { class: "large" }, "Settings"),
    f ? section(null, [linkRow(myProfilePage, avatar(f.me, 56), h("div", { class: "grow" }, h("div", { style: "font-weight:600;font-size:20px" }, f.me.name), h("div", { class: "sub" }, f.me.email))),
      buttonRow("Change Password", changePasswordDialog, false, "key-round")]) : null,
    section(f?.family?.name || "Family", [
      ...(f?.parents || []).map((p) => row(h("div", { class: "grow" }, p.id === f.me?.id ? `${p.name} (You)` : p.name), h("div", { class: "value" }, p.role === "organiser" ? "Organiser" : "Parent"))),
      buttonRow("Invite a Parent", async () => {
        const r = await api("POST", "/v1/family/invites");
        inviteBox.hidden = false;
        inviteBox.replaceChildren(h("div", { class: "key" }, r.code),
          h("p", { class: "notice", style: "text-align:center;margin:0 16px 12px" }, "They sign up for ReThink, then enter this code in Settings › Join a Family. It works once, for 7 days."));
      }, false, "plus"),
      inviteBox,
      buttonRow("Join a Family", joinDialog, false, "users"),
    ]),
    f ? section("Emails", [
      row(icon("mail"), h("div", { class: "grow" }, h("div", {}, "Email Me Each Alert"), h("div", { class: "sub" }, "What it's about and where, not the message")),
        toggle(!!f.me.emailAlerts, emailSetting("emailAlerts"))),
      row(icon("calendar-clock"), h("div", { class: "grow" }, h("div", {}, "Weekly Email"), h("div", { class: "sub" }, "Each child's week, on Sundays")),
        toggle(!!f.me.weeklyEmail, emailSetting("weeklyEmail"))),
    ], `Sent to ${f.me.email}.`) : null,
    section("Appearance", [row(themeIcon, h("div", { class: "grow" }, "Theme"),
      picker([["light", "Light"], ["dark", "Dark"], ["system", "Automatic"]], window.theme.get(), (t) => {
        setTimeout(async () => { await window.theme.set(t); swapIcon(themeIcon, THEME_ICON[t]); }, CLOSE + 20);
      }))],
    ),
    section("Privacy", [
      linkRow(() => { location.href = "/privacy.html"; }, icon("file-text"), h("div", { class: "grow" }, "Privacy Policy")),
      linkRow(() => { location.href = "/terms.html"; }, icon("shield-check"), h("div", { class: "grow" }, "Terms of Service")),
      buttonRow("Download My Family's Data", attempt("Couldn't Download Your Data", async () => {
        const data = await api("GET", "/v1/me/export");
        const a = h("a", { href: URL.createObjectURL(new Blob([JSON.stringify(data, null, 2)], { type: "application/json" })), download: `rethink-data-${new Date().toISOString().slice(0, 10)}.json` });
        document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      }), false, "download"),
    ]),
    section(null, [buttonRow("Sign Out", signOut), buttonRow("Delete Account", deleteDialog, true)]), err);
}

function promptDialog(title, text, fields, submitLabel, run, danger) {
  const err = errorBox();
  const dlg = h("dialog", { oncancel: (e) => { e.preventDefault(); dismiss(dlg); } }, h("form", {
    class: "inner",
    onsubmit: async (e) => {
      e.preventDefault();
      try { await run(...fields.map((f) => f.value)); dismiss(dlg); } catch (e2) { showError(err, e2); }
    },
  }, h("h1", { class: "large", style: "font-size:28px" }, title), text ? h("p", { class: "notice" }, text) : null,
  section(null, fields.map((f) => row(f))), err,
  h("div", { class: "buttons" }, h("button", { class: "btn secondary", type: "button", onclick: () => { dismiss(dlg); } }, "Cancel"),
    h("button", { class: "btn" + (danger ? " danger" : ""), type: "submit" }, submitLabel))));
  document.body.append(dlg);
  dlg.showModal();
  fields[0]?.focus();
}

/**
 * Edits a profile: the picture (chosen on this computer or phone, made small here), the name, and for a parent
 * their email. save({ name, email, password, photo }) gets photo undefined (as it was), null (taken away) or
 * base64 JPEG.
 */
/**
 * A page for a picture, name and (for a parent) email, or (for a child) date of birth: a whole page, like the app's,
 * not a pop-up. Back leaves it unsaved ([back]); Save saves, then [done]. It's built once, so drawing the page again
 * (the window widening, say) keeps what was typed.
 */
function profilePage({ title, who, withEmail, withBirth, save, back, done }) {
  const err = errorBox();
  let photo, pictured = !!who.photo;
  const face = h("div", { class: "face" }, avatar(who, 96));
  const file = h("input", { type: "file", accept: "image/*", hidden: true, onchange: async () => {
    const chosen = file.files?.[0];
    file.value = "";
    if (!chosen) return;
    try {
      const small = await shrinkPhoto(chosen);
      photo = small.data;
      face.replaceChildren(avatar(who.name, 96, small.url));
      if (!still()) face.firstChild.animate([{ transform: "scale(.9)", opacity: 0.4 }, { transform: "none", opacity: 1 }], { duration: 420, easing: "cubic-bezier(.34, 1.4, .64, 1)" });
      pictured = true;
      remove.hidden = false;
      choose.textContent = "Change Picture";
      err.hidden = true;
    } catch (e) { showError(err, e.message?.includes("detailed") ? e : new Error("That picture couldn't be opened. Try a JPEG or PNG.")); }
  } });
  const remove = h("button", { type: "button", class: "btn small secondary destructive", hidden: !pictured, onclick: () => {
    photo = null;
    pictured = false;
    face.replaceChildren(avatar(who.name, 96));
    remove.hidden = true;
    choose.textContent = "Add Picture";
  } }, "Remove");
  const choose = h("button", { type: "button", class: "btn small secondary", onclick: () => file.click() }, pictured ? "Change Picture" : "Add Picture");
  const name = h("input", { type: "text", value: who.name, placeholder: "Name", autocomplete: withEmail ? "name" : "off", maxlength: withEmail ? 60 : 40, "aria-label": "Name" });
  const email = withEmail ? h("input", { type: "email", value: who.email, placeholder: "Email", autocomplete: "email", "aria-label": "Email" }) : null;
  const password = withEmail ? h("input", { type: "password", placeholder: "Current password", autocomplete: "current-password", "aria-label": "Current password" }) : null;
  const passwordRow = password ? row(password) : null;
  const born = withBirth ? birthPicker(who.birthDate ?? null) : null;
  const emailNote = withEmail ? h("p", { class: "notice", hidden: true }, "To change your email, enter your current password.") : null;
  if (email) {
    passwordRow.hidden = true;
    email.oninput = () => {
      const changed = email.value.trim().toLowerCase() !== who.email.toLowerCase();
      passwordRow.hidden = !changed;
      emailNote.hidden = !changed;
    };
  }
  const saveBtn = h("button", { class: "btn", type: "submit" }, "Save");
  const form = h("form", {
    class: "profile-page",
    onsubmit: async (e) => {
      e.preventDefault();
      saveBtn.disabled = true;
      try {
        await save({ name: name.value.trim(), email: email?.value.trim(), password: password?.value || undefined, photo, birthDate: born?.read() });
        toast("Profile saved", "check");
        move = "pop";
        done();
      } catch (e2) { showError(err, e2); }
      finally { saveBtn.disabled = false; }
    },
  }, h("h1", { class: "large" }, title),
  h("div", { class: "edit-face" }, face, h("div", { class: "buttons" }, choose, remove), file),
  section(null, [row(name), email ? row(email) : null, passwordRow, born ? dateRow(born) : null]), emailNote, err, saveBtn);
  open(() => show(nav("", back), form));
}

/** The parent's own profile: picture, name and email. */
function myProfilePage() {
  const me = state.family?.me;
  if (!me) return;
  profilePage({ title: "Your Profile", who: me, withEmail: true, back: close, done: close, save: async ({ name, email, password, photo }) => {
    if (!name) throw new Error("Enter your name.");
    await api("PATCH", "/v1/me", { name, email, password });
    if (photo !== undefined) await api(photo ? "PUT" : "DELETE", "/v1/me/photo", photo ? { photo } : undefined);
    await refresh();
  } });
}

/** A child's profile, changed by their parent (a child's own changes, from their phone, come as requests). */
function childProfilePage(c) {
  const toChild = () => { refresh(); open(() => childPage(c.id)); };
  profilePage({ title: `${c.name}'s Profile`, who: c, withEmail: false, withBirth: true, back: () => open(() => childPage(c.id)), done: toChild,
    save: async ({ name, photo, birthDate }) => {
      if (!name) throw new Error("Enter their name.");
      const change = { ...(name !== c.name ? { name } : {}), ...(birthDate !== (c.birthDate ?? null) ? { birthDate } : {}) };
      if (Object.keys(change).length) await api("PATCH", `/v1/children/${c.id}`, change);
      if (photo !== undefined) await api(photo ? "PUT" : "DELETE", `/v1/children/${c.id}/photo`, photo ? { photo } : undefined);
    } });
}

function changePasswordDialog() {
  promptDialog("Change Password", "You'll stay signed in here and be signed out everywhere else.",
    [h("input", { type: "password", placeholder: "Current password", autocomplete: "current-password" }), h("input", { type: "password", placeholder: "New password (8 or more characters)", autocomplete: "new-password" })],
    "Save", async (current, password) => { await api("POST", "/v1/me/password", { current, password }); toast("Password changed", "key-round"); });
}

function joinDialog() {
  promptDialog("Join a Family", "Enter the invite code another parent made. You'll leave your current family.",
    [h("input", { type: "text", placeholder: "XXXX-XXXX", autocomplete: "off" })], "Join",
    async (code) => { await api("POST", "/v1/family/join", { code }); await refresh(); render(); toast(`You joined ${state.family?.family?.name || "the family"}`, "users"); });
}

function deleteDialog() {
  promptDialog("Delete Account", "If you're the only parent in your family, your children, their linked phones, alerts and screen time are deleted too. This can't be undone.",
    [h("input", { type: "password", placeholder: "Password", autocomplete: "current-password" })], "Delete",
    async (password) => { await api("DELETE", "/v1/me", { password }); signOut(); }, true);
}

// ---- ReThink for Computers' window ----------------------------------------------------------------------
// On Windows and Linux the app's window has no system title bar. Its buttons sit at the top right, level with
// ReThink at the top of the sidebar, and the window moves by dragging the top of the page (the ReThink row, or any
// empty space along the top); double-clicking there fills the screen with it, or not. Without the sidebar (a
// narrow window, or signed out) a slim bar has ReThink on the left and the buttons on the right. (A Mac keeps its
// own title bar.)
if (window.RETHINK_DESKTOP) document.documentElement.classList.add("desktop-app");
// Rings showing what has focus only while the keyboard's being used to move around (Tab, the arrows), not after a tap.
addEventListener("keydown", (e) => { if (e.key === "Tab" || (e.key.startsWith("Arrow") && !e.target.matches?.("input, textarea"))) document.documentElement.classList.add("keys"); }, true);
addEventListener("pointerdown", () => document.documentElement.classList.remove("keys"), true); // style.css: no scrollbars there
async function windowFrame() {
  const ipc = window.__TAURI_INTERNALS__;
  if (window.RETHINK_DESKTOP?.frame !== "buttons" || !ipc?.invoke) return;
  const label = ipc.metadata?.currentWindow?.label || "main";
  const win = (command) => ipc.invoke(`plugin:window|${command}`, { label });
  // Only if the window can be worked from here; if not, the app puts the system's title bar back.
  try { await win("is_maximized"); } catch { return; }
  document.documentElement.classList.add("framed");
  const button = (name, label, onclick, cls) => h("button", { type: "button", class: "frame-button" + (cls ? " " + cls : ""),
    "aria-label": label, title: label, tabindex: -1, onclick }, glyph(name, 15, 1.6));
  const max = button("square", "Maximise", () => win("toggle_maximize"));
  const bar = h("div", { class: "frame" }, h("div", { class: "frame-brand" }, logo(), "ReThink"),
    h("div", { class: "frame-buttons" }, button("minus", "Minimise", () => win("minimize")), max, button("x", "Close", () => win("close"), "close")));
  // The window moves from the top of the page: the bar, or anything there that isn't a button, a link or a box.
  addEventListener("mousedown", (e) => {
    if (e.button !== 0 || !(e.target instanceof Element)) return;
    const top = bar.classList.contains("floating") ? 60 : bar.offsetHeight;
    if (e.clientY > top || !e.target.closest(".frame, .sidebar, main")) return;
    if (e.target.closest("button, a, input, select, textarea, label, [role=button], [role=switch], [contenteditable]")) return;
    e.preventDefault();
    win(e.detail === 2 ? "toggle_maximize" : "start_dragging").catch(() => {});
  });
  // Beside the sidebar the buttons float level with ReThink; otherwise they're in the bar.
  const wide = matchMedia("(min-width: 1000px)");
  const place = () => bar.classList.toggle("floating", wide.matches && document.body.classList.contains("signed-in"));
  wide.addEventListener("change", place);
  new MutationObserver(place).observe(document.body, { attributes: true, attributeFilter: ["class"] });
  place();
  document.body.append(bar);
  const sync = () => win("is_maximized").then((on) => {
    max.replaceChildren(glyph(on ? "restore" : "square", 15, 1.6));
    max.title = on ? "Restore" : "Maximise";
    max.setAttribute("aria-label", max.title);
  }).catch(() => {});
  addEventListener("resize", sync);
  sync();
  location.href = "/desktop/frame"; // tells the app it's drawn (the app catches this; the page stays)
}
windowFrame();

// Signed in: the page's shape now, the family once it's fetched. Signed out: the sign-in page, drawn once. Back from
// Google: signed in with it first.
const googleAnswer = location.hash.startsWith("#google&") && !state.token;
if (googleAnswer) backFromGoogle();
// (The computer app brings Google's answer back to this page, which may already be here.)
addEventListener("hashchange", () => { if (location.hash.startsWith("#google&") && !state.token) backFromGoogle(); });
// The toasts' corner is there from the start, so a screen reader is already listening when the first one comes.
toasts = h("div", { class: "toasts", "aria-live": "polite" });
document.body.append(toasts);
if (!googleAnswer) {
  if (state.token) refresh();
  render();
}
