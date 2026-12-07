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

// How the next page arrives: "push" slides in from the right, "pop" from the left, "fade" fades in, null shows it
// at once (a refresh, a tab). Set just before the page changes, used by the next show().
let move = null;
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
const IOS_EASE = "cubic-bezier(0.32, 0.72, 0, 1)";

function show(...kids) {
  $app.replaceChildren(...kids.flat().filter((k) => k !== null && k !== undefined && k !== false));
  const m = move;
  move = null;
  if (!m || reduceMotion.matches || !$app.animate) return;
  const from = m === "push" ? "translateX(48px)" : m === "pop" ? "translateX(-48px)" : "translateY(10px)";
  $app.animate([{ opacity: 0, transform: from }, { opacity: 1, transform: "none" }], { duration: m === "fade" ? 360 : 420, easing: IOS_EASE });
}

/** A placeholder while a page loads: shown without using up the page's arrival animation. */
function showLoading(...kids) {
  const m = move;
  show(...kids);
  move = m;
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
  "key-round": '<path d="M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z" /><circle cx="16.5" cy="7.5" r=".5" fill="currentColor" />',
  "server": '<rect width="20" height="8" x="2" y="2" rx="2" ry="2" /><rect width="20" height="8" x="2" y="14" rx="2" ry="2" /><line x1="6" x2="6.01" y1="6" y2="6" /><line x1="6" x2="6.01" y1="18" y2="18" />',
  "log-out": '<path d="m16 17 5-5-5-5" /><path d="M21 12H9" /><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />',
  "mail": '<path d="m22 7-8.991 5.727a2 2 0 0 1-2.009 0L2 7" /><rect x="2" y="4" width="20" height="16" rx="2" />',
  "qr-code": '<rect width="5" height="5" x="3" y="3" rx="1" /><rect width="5" height="5" x="16" y="3" rx="1" /><rect width="5" height="5" x="3" y="16" rx="1" /><path d="M21 16h-3a2 2 0 0 0-2 2v3" /><path d="M21 21v.01" /><path d="M12 7v3a2 2 0 0 1-2 2H7" /><path d="M3 12h.01" /><path d="M12 3h.01" /><path d="M12 16v.01" /><path d="M16 12h1" /><path d="M21 12v.01" /><path d="M12 21v-1" />',
  "clock": '<circle cx="12" cy="12" r="10" /><path d="M12 6v6l4 2" />',
  "trash-2": '<path d="M10 11v6" /><path d="M14 11v6" /><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6" /><path d="M3 6h18" /><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" />',
  "map-pin": '<path d="M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0" /><circle cx="12" cy="10" r="3" />',
  "x": '<path d="M18 6 6 18" /><path d="m6 6 12 12" />',
  "circle": '<circle cx="12" cy="12" r="10" />',
  "hand": '<path d="M18 11V6a2 2 0 0 0-2-2 2 2 0 0 0-2 2" /><path d="M14 10V4a2 2 0 0 0-2-2 2 2 0 0 0-2 2v2" /><path d="M10 10.5V6a2 2 0 0 0-2-2 2 2 0 0 0-2 2v8" /><path d="M18 8a2 2 0 1 1 4 0v6a8 8 0 0 1-8 8h-2c-2.8 0-4.5-.86-5.99-2.34l-3.6-3.6a2 2 0 0 1 2.83-2.82L7 15" />',
  "volume-2": '<path d="M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z" /><path d="M16 9a5 5 0 0 1 0 6" /><path d="M19.364 18.364a9 9 0 0 0 0-12.728" />',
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
// ReThink's own solid tab bar symbols (on a 24 × 24 grid; the family is wider than it). The bell's outline is
// Lucide's "bell" (ISC licence), filled and with a knob.
const SYMBOLS = {
  "tab.family": ["M5.2,1.9 C6.65,1.9,7.83,3.08,7.83,4.53 C7.83,5.98,6.65,7.15,5.2,7.15 C3.75,7.15,2.57,5.98,2.57,4.53 C2.57,3.08,3.75,1.9,5.2,1.9 Z", "M2.47,9.17 L3.51,13.62 L6.89,13.62 L7.93,9.17 L7.11,8.57 L3.29,8.57 Z", "M3.24,13.02 L1.71,20.91 C1.6,21.45,1.96,21.98,2.5,22.08 C3.04,22.19,3.57,21.83,3.67,21.29 L5.2,13.4 C5.31,12.86,4.95,12.34,4.41,12.23 C3.87,12.13,3.34,12.48,3.24,13.02 Z", "M5.2,13.4 L6.73,21.29 C6.83,21.83,7.36,22.19,7.9,22.08 C8.44,21.98,8.8,21.45,8.69,20.91 L7.16,13.02 C7.06,12.48,6.53,12.13,5.99,12.23 C5.45,12.34,5.09,12.86,5.2,13.4 Z", "M18.8,1.9 C20.25,1.9,21.43,3.08,21.43,4.53 C21.43,5.98,20.25,7.15,18.8,7.15 C17.35,7.15,16.17,5.98,16.17,4.53 C16.17,3.08,17.35,1.9,18.8,1.9 Z", "M16.07,9.17 L17.11,13.62 L20.49,13.62 L21.53,9.17 L20.71,8.57 L16.89,8.57 Z", "M16.84,13.02 L15.31,20.91 C15.2,21.45,15.56,21.98,16.1,22.08 C16.64,22.19,17.17,21.83,17.27,21.29 L18.8,13.4 C18.91,12.86,18.55,12.34,18.01,12.23 C17.47,12.13,16.94,12.48,16.84,13.02 Z", "M18.8,13.4 L20.33,21.29 C20.43,21.83,20.96,22.19,21.5,22.08 C22.04,21.98,22.4,21.45,22.29,20.91 L20.76,13.02 C20.66,12.48,20.13,12.13,19.59,12.23 C19.05,12.34,18.69,12.86,18.8,13.4 Z", "M12,9 C12.94,9,13.7,9.76,13.7,10.7 C13.7,11.64,12.94,12.41,12,12.41 C11.06,12.41,10.3,11.64,10.3,10.7 C10.3,9.76,11.06,9,12,9 Z", "M10.23,13.72 L10.9,16.6 L13.1,16.6 L13.77,13.72 L13.24,13.32 L10.76,13.32 Z", "M10.53,16.17 L9.54,21.08 C9.45,21.54,9.74,21.99,10.21,22.08 C10.67,22.18,11.11,21.88,11.21,21.42 L12.2,16.5 C12.29,16.04,11.99,15.6,11.53,15.5 C11.07,15.41,10.62,15.71,10.53,16.17 Z", "M11.8,16.5 L12.79,21.42 C12.89,21.88,13.33,22.18,13.79,22.08 C14.26,21.99,14.55,21.54,14.46,21.08 L13.47,16.17 C13.38,15.71,12.93,15.41,12.47,15.5 C12.01,15.6,11.71,16.04,11.8,16.5 Z", "M2.21,9.33 L-1.36,13.55 C-1.72,13.98,-1.67,14.61,-1.25,14.96 C-0.82,15.32,-0.19,15.27,0.16,14.85 L3.74,10.62 C4.09,10.2,4.04,9.57,3.62,9.21 C3.2,8.85,2.57,8.91,2.21,9.33 Z", "M20.26,10.62 L23.84,14.85 C24.19,15.27,24.82,15.32,25.25,14.96 C25.67,14.61,25.72,13.98,25.36,13.55 L21.79,9.33 C21.43,8.91,20.8,8.85,20.38,9.21 C19.96,9.57,19.91,10.2,20.26,10.62 Z", "M6.6,10.54 L7.93,12.47 C8.24,12.92,8.86,13.04,9.32,12.72 C9.77,12.41,9.89,11.79,9.57,11.33 L8.25,9.41 C7.94,8.95,7.32,8.84,6.86,9.15 C6.41,9.46,6.29,10.08,6.6,10.54 Z", "M15.75,9.41 L14.43,11.33 C14.11,11.79,14.23,12.41,14.68,12.72 C15.14,13.04,15.76,12.92,16.07,12.47 L17.4,10.54 C17.71,10.08,17.59,9.46,17.14,9.15 C16.68,8.84,16.06,8.95,15.75,9.41 Z", "M11.28,13.6 L9.4,11.35 C9.1,10.99,8.56,10.95,8.2,11.25 C7.84,11.55,7.8,12.09,8.1,12.45 L9.98,14.69 C10.28,15.05,10.82,15.1,11.18,14.8 C11.54,14.5,11.58,13.96,11.28,13.6 Z", "M14.02,14.69 L15.9,12.45 C16.2,12.09,16.16,11.55,15.8,11.25 C15.44,10.95,14.9,10.99,14.6,11.35 L12.72,13.6 C12.42,13.96,12.46,14.5,12.82,14.8 C13.18,15.1,13.72,15.05,14.02,14.69 Z"],
  "tab.bell": ["M12,2.05 C12.66,2.05,13.19,2.6,13.19,3.28 C13.19,3.95,12.66,4.5,12,4.5 C11.34,4.5,10.81,3.95,10.81,3.28 C10.81,2.6,11.34,2.05,12,2.05 Z", "M3.7,16.24 C3.45,16.53,3.38,16.94,3.53,17.29 C3.68,17.65,4.02,17.88,4.4,17.88 L19.6,17.88 C19.98,17.88,20.32,17.65,20.47,17.3 C20.62,16.94,20.56,16.53,20.3,16.24 C19.04,14.9,17.7,13.47,17.7,9.06 C17.7,5.81,15.15,3.18,12,3.18 C8.85,3.18,6.3,5.81,6.3,9.06 C6.3,13.47,4.96,14.9,3.7,16.24 Z", "M9.72,19.25 L14.28,19.25 C14.28,20.72,13.24,21.8,12,21.8 C10.76,21.8,9.72,20.72,9.72,19.25 Z"],
  "tab.gear": ["M12,3.4 C16.75,3.4,20.6,7.25,20.6,12 C20.6,16.75,16.75,20.6,12,20.6 C7.25,20.6,3.4,16.75,3.4,12 C3.4,7.25,7.25,3.4,12,3.4 Z M12,5 C8.13,5,5,8.13,5,12 C5,15.87,8.13,19,12,19 C15.87,19,19,15.87,19,12 C19,8.13,15.87,5,12,5 Z", "M20.28,11.41 L22.34,11.51 L22.34,12.49 L20.28,12.59 Z", "M20.15,13.57 L22.11,14.2 L21.86,15.15 L19.84,14.72 Z", "M19.47,15.63 L21.2,16.75 L20.71,17.59 L18.87,16.65 Z", "M18.27,17.43 L19.66,18.97 L18.97,19.66 L17.43,18.27 Z", "M16.65,18.87 L17.59,20.71 L16.75,21.2 L15.63,19.47 Z", "M14.72,19.84 L15.15,21.86 L14.2,22.11 L13.57,20.15 Z", "M12.59,20.28 L12.49,22.34 L11.51,22.34 L11.41,20.28 Z", "M10.43,20.15 L9.8,22.11 L8.85,21.86 L9.28,19.84 Z", "M8.37,19.47 L7.25,21.2 L6.41,20.71 L7.35,18.87 Z", "M6.57,18.27 L5.03,19.66 L4.34,18.97 L5.73,17.43 Z", "M5.13,16.65 L3.29,17.59 L2.8,16.75 L4.53,15.63 Z", "M4.16,14.72 L2.14,15.15 L1.89,14.2 L3.85,13.57 Z", "M3.72,12.59 L1.66,12.49 L1.66,11.51 L3.72,11.41 Z", "M3.85,10.43 L1.89,9.8 L2.14,8.85 L4.16,9.28 Z", "M4.53,8.37 L2.8,7.25 L3.29,6.41 L5.13,7.35 Z", "M5.73,6.57 L4.34,5.03 L5.03,4.34 L6.57,5.73 Z", "M7.35,5.13 L6.41,3.29 L7.25,2.8 L8.37,4.53 Z", "M9.28,4.16 L8.85,2.14 L9.8,1.89 L10.43,3.85 Z", "M11.41,3.72 L11.51,1.66 L12.49,1.66 L12.59,3.72 Z", "M13.57,3.85 L14.2,1.89 L15.15,2.14 L14.72,4.16 Z", "M15.63,4.53 L16.75,2.8 L17.59,3.29 L16.65,5.13 Z", "M17.43,5.73 L18.97,4.34 L19.66,5.03 L18.27,6.57 Z", "M18.87,7.35 L20.71,6.41 L21.2,7.25 L19.47,8.37 Z", "M19.84,9.28 L21.86,8.85 L22.11,9.8 L20.15,10.43 Z", "M12,12.5 L19.2,12.5 C19.48,12.5,19.7,12.28,19.7,12 C19.7,11.72,19.48,11.5,19.2,11.5 L12,11.5 C11.72,11.5,11.5,11.72,11.5,12 C11.5,12.28,11.72,12.5,12,12.5 Z", "M11.57,11.75 L7.97,17.99 C7.83,18.22,7.91,18.53,8.15,18.67 C8.39,18.81,8.69,18.72,8.83,18.49 L12.43,12.25 C12.57,12.01,12.49,11.71,12.25,11.57 C12.01,11.43,11.71,11.51,11.57,11.75 Z", "M12.43,11.75 L8.83,5.51 C8.69,5.28,8.39,5.19,8.15,5.33 C7.91,5.47,7.83,5.78,7.97,6.01 L11.57,12.25 C11.71,12.49,12.01,12.57,12.25,12.43 C12.49,12.29,12.57,11.99,12.43,11.75 Z", "M12,10.85 C12.64,10.85,13.15,11.36,13.15,12 C13.15,12.64,12.64,13.15,12,13.15 C11.36,13.15,10.85,12.64,10.85,12 C10.85,11.36,11.36,10.85,12,10.85 Z"],
};
/** A solid tab bar symbol, 28 px tall as on the iPhone, in a 34 px wide box (the family is wider than it is tall). */
function symbol(name) {
  const svg = document.createElementNS(SVG, "svg");
  for (const [k, v] of Object.entries({ viewBox: "-2.57 0 29.14 24", width: 34, height: 28, fill: "currentColor", "aria-hidden": "true", class: "glyph" })) svg.setAttribute(k, v);
  for (const d of SYMBOLS[name]) { const p = document.createElementNS(SVG, "path"); p.setAttribute("d", d); svg.append(p); }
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
  location: "Location off", notifications: "Notifications off",
};

/** A person's picture: the default contact picture, a white silhouette on grey, the same for everyone. */
function avatar(name, size = 40) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 100 100");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = '<circle cx="50" cy="40" r="18" fill="#fff"/><ellipse cx="50" cy="96" rx="35" ry="31" fill="#fff"/>';
  return h("div", { class: "avatar", style: `width:${size}px;height:${size}px`, title: name || "" }, svg);
}
/** A Settings-style icon: a white symbol on a grey glass tile, like iOS 26's Clear icons. */
const icon = (name) => h("div", { class: "icon-box" }, glyph(name, 18, 2.2));
const section = (header, rows, footer) => h("div", { class: "section" }, header ? h("div", { class: "header" }, header) : null,
  h("div", { class: "list" }, rows), footer ? h("div", { class: "footer" }, footer) : null);
function row(...kids) {
  const r = h("div", { class: "row" + (kids[0]?.classList?.contains("icon-box") ? " icon" : "") }, kids);
  // A switch is named by its row's words, for screen readers.
  const sw = r.querySelector("input.switch:not([aria-label])");
  const words = r.querySelector(".grow");
  if (sw && words) sw.setAttribute("aria-label", words.textContent);
  return r;
}
const linkRow = (onclick, ...kids) => h("div", { class: "row link" + (kids[0]?.classList?.contains("icon-box") ? " icon" : ""), onclick, tabindex: 0, role: "button" }, kids);
const buttonRow = (label, onclick, destructive, iconName) => h("div", { class: "row button" + (destructive ? " destructive" : "") + (iconName ? " icon" : ""), onclick, tabindex: 0, role: "button" },
  iconName ? icon(iconName) : null, label);
const toggle = (checked, onchange) => h("input", { type: "checkbox", role: "switch", class: "switch", checked, onchange: (e) => onchange(e.target.checked) });
const errorBox = () => h("div", { class: "error", hidden: true });
function showError(box, e) { box.textContent = e.message || String(e); box.hidden = false; }

function nav(title, back, action) {
  return h("div", { class: "nav" },
    back ? h("button", { class: "back", "aria-label": "Back", title: "Back", onclick: () => { move = "pop"; back(); } }, glyph("chevron-left", 22, 2.4)) : null,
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
    logo(),
    h("h1", { class: "large", style: "text-align:center" }, mode === "signup" ? "Create Account" : mode === "recover" ? "Reset Password" : "ReThink"),
    h("p", { class: "subtitle", style: "text-align:center;margin-top:-6px" },
      mode === "recover" ? "Use the recovery key you saved when you created your account." : "Kinder messages, and a family that's looking out for each other."),
    form,
    h("div", { style: "text-align:center;margin-top:20px;display:grid;gap:10px" },
      mode !== "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); move = "fade"; authPage("signin"); } }, "Sign in instead") : null,
      mode !== "signup" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); move = "fade"; authPage("signup"); } }, "Create an account") : null,
      mode === "signin" ? h("a", { href: "#", onclick: (e) => { e.preventDefault(); move = "fade"; authPage("recover"); } }, "Forgot password?") : null)));
  (mode === "signup" ? name : email).focus();
}

/** The app's icon: a white key with a heart on it, on black. */
function logo() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "26 26 56 56");
  svg.innerHTML = '<path fill="#fff" d="M38,34h32a6,6 0,0 1,6 6v28a6,6 0,0 1,-6 6h-32a6,6 0,0 1,-6 -6v-28a6,6 0,0 1,6 -6z"/>' +
    '<path fill="#000" d="M54,64.5l-1.6,-1.45C46.7,57.9 43,54.55 43,50.45c0,-3.35 2.6,-5.95 5.95,-5.95c1.9,0 3.7,0.88 5.05,2.27c1.35,-1.39 3.15,-2.27 5.05,-2.27c3.35,0 5.95,2.6 5.95,5.95c0,4.1 -3.7,7.45 -9.4,12.6z"/>';
  return h("div", { class: "logo", "aria-hidden": "true" }, svg);
}

function recoveryPage(key, token) {
  move = "push";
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

/** The tab the last tab bar showed, so the next one can slide its selection over from there. */
let tabWas = null;

function tabBar() {
  const ids = ["family", "alerts", "settings"];
  const tab = (id, name, label) => h("button", { class: state.tab === id ? "on" : "", "aria-current": state.tab === id ? "page" : null,
    onclick: () => { if (state.tab !== id) { state.tab = id; render(); } } }, symbol(name), label);
  const buttons = [tab("family", "tab.family", "Family"), tab("alerts", "tab.bell", "Alerts"), tab("settings", "tab.gear", "Settings")];
  const lens = h("span", { class: "lens", "aria-hidden": "true" });
  const now = ids.indexOf(state.tab), from = tabWas;
  tabWas = now;
  requestAnimationFrame(() => slideLens(lens, buttons[from], buttons[now]));
  return h("nav", { class: "tabs" }, lens, ...buttons);
}

/**
 * Puts the selection under the chosen tab. Coming from another tab it slides over on a spring (SwiftUI's
 * response .55, damping .75) and, as on the iPhone, lifts into a clear glass lens while it moves: up to 5 px
 * wider and 4 px taller on each side, the grey clearing and a fine edge showing, then settles back.
 */
function slideLens(lens, from, to) {
  const at = (b) => ({ x: b.offsetLeft, w: b.offsetWidth });
  const b = at(to);
  Object.assign(lens.style, { width: b.w + "px", transform: `translateX(${b.x}px)` });
  if (!from || from === to || reduceMotion.matches || !lens.animate) return;
  const a = at(from);
  const rgba = (c) => { const v = c.match(/[\d.]+/g).map(Number); return { rgb: v.slice(0, 3).join(","), a: v.length > 3 ? v[3] : 1 }; };
  const css = getComputedStyle(lens), fill = rgba(css.backgroundColor), edge = rgba(css.color);
  const w0 = (2 * Math.PI) / 0.55, z = 0.75, wd = w0 * Math.sqrt(1 - z * z), ms = 800, frames = [];
  for (let i = 0; i <= 48; i++) {
    const t = (i / 48) * (ms / 1000);
    const p = 1 - Math.exp(-z * w0 * t) * (Math.cos(wd * t) + ((z * w0) / wd) * Math.sin(wd * t));
    const swell = Math.sin(Math.PI * Math.min(t / 0.42, 1));
    frames.push({
      transform: `translateX(${a.x + (b.x - a.x) * p - 5 * swell}px)`, width: `${a.w + (b.w - a.w) * p + 10 * swell}px`,
      top: `${5 - 4 * swell}px`, bottom: `${5 - 4 * swell}px`,
      backgroundColor: `rgba(${fill.rgb},${fill.a * (1 - 0.45 * swell)})`,
      boxShadow: `inset 0 0 0 1px rgba(${edge.rgb},${edge.a * swell})`,
    });
  }
  lens.animate(frames, { duration: ms, easing: "linear" });
}

function open(view) { move = move || "push"; state.view = view; view(); window.scrollTo(0, 0); }
function close() { move = move || "pop"; state.view = null; refresh(); render(); }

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
      avatar(c.name, 48),
      h("div", { class: "grow" }, h("div", { style: "font-weight:600" }, c.name), h("div", { class: "sub" }, childSummary(c))))))
      : f ? section(null, [h("div", { class: "row center", style: "flex-direction:column;padding:24px" },
        h("div", { style: "font-weight:600" }, "Add Your First Child"),
        h("div", { class: "notice" }, "Then link their phone, choose their limits and get alerts."))]) : null,
    section(null, [buttonRow("Add Child", addChildDialog, false, "plus")]));
}

function childSummary(c) {
  const n = (c.devices || []).length;
  const parts = [n === 0 ? "No phone linked" : n === 1 ? "1 phone" : `${n} phones`];
  if (c.todayMinutes) parts.push(`${minutes(c.todayMinutes)} today`);
  if (c.alertsToday) parts.push(c.alertsToday === 1 ? "1 alert" : `${c.alertsToday} alerts`);
  return parts.join(" · ");
}

/**
 * An iOS 26 alert: a title, a message and capsule buttons, side by side when there are two. Resolves with the value
 * of the button chosen, or null if it's dismissed with Escape. Used instead of the browser's own alert and confirm.
 */
function ask(title, message, buttons) {
  return new Promise((resolve) => {
    const finish = (value) => { dlg.close(); dlg.remove(); resolve(value); };
    const dlg = h("dialog", { class: "alert", role: "alertdialog", "aria-labelledby": "alert-title", oncancel: (e) => { e.preventDefault(); finish(null); } },
      h("div", { class: "inner" }, h("h2", { id: "alert-title" }, title), message ? h("p", {}, message) : null,
        h("div", { class: buttons.length === 2 ? "buttons" : "buttons stacked" }, buttons.map((b) =>
          h("button", { class: `btn ${b.kind || "secondary"}`, type: "button", onclick: () => finish(b.value) }, b.label)))));
    document.body.append(dlg);
    dlg.showModal();
    dlg.querySelector(".btn:not(.destructive)")?.focus();
  });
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
        h("p", { class: "subtitle" }, `${link?.device?.name || "The phone"} now belongs to ${child.name}. Next, ${child.name} turns on ${link?.device?.platform === "android" ? "ReThink Protection" : "ReThink Keyboard"}: the app shows them how.`),
        h("button", { class: "btn", onclick: back }, "Done"))
      : page.startsWith("claimed")
        ? h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, "Approve This Phone?"),
          h("p", { class: "subtitle" }, `“${link.device.name}” wants to link to ${child.name}${link.device.model ? ` (${link.device.model})` : ""}. Only approve it if it's ${child.name}'s phone and it's in front of you.`),
          h("div", { class: "buttons" }, h("button", { class: "btn secondary", onclick: () => decideLink(false) }, "Don't Allow"),
            h("button", { class: "btn", onclick: () => decideLink(true) }, "Approve")))
        : h("div", { class: "center-page", style: "margin-top:4vh;text-align:center" }, h("h1", { class: "large" }, `Link ${child.name}'s Phone`),
          h("p", { class: "subtitle" }, `On ${child.name}'s phone, open ReThink and choose to set up a child's phone, then scan this code with the phone's camera or type the numbers.`),
          offer ? qrCard(offer.url, `QR code for linking ${child.name}'s phone`) : null,
          offer ? h("div", { class: "code" }, offer.code.slice(0, 3) + " " + offer.code.slice(3)) : h("p", {}, "…"),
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
async function childPage(id) {
  const current = state.view;
  showLoading(nav("", close), h("p", { class: "notice" }, "Loading…"));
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
    saveTimer = setTimeout(() => api("PUT", `/v1/children/${id}/policy`, { policy: p }).catch((e) => tell("Couldn't Save the Change", e.message)), 500);
  };
  const set = (fn) => (v) => { fn(v); save(); };
  const draw = () => {
    const max = Math.max(60, ...week.days.map((x) => x.minutes));
    const st = p.screenTime;
    show(nav("", close),
      h("div", { class: "hero" }, avatar(c.name, 84), h("h2", {}, c.name), c.birthYear ? h("p", {}, `Age ${new Date().getFullYear() - c.birthYear}`) : null),
      section("Screen Time", [
        h("div", { class: "row", style: "display:block" },
          h("div", { class: "notice" }, "Today"), h("div", { class: "big" }, minutes(d.today.minutes)),
          d.today.bonusMinutes ? h("div", { class: "notice" }, `Includes ${minutes(d.today.bonusMinutes)} of extra time`) : null,
          week.days.some((x) => x.minutes > 0) ? h("div", { class: "bars" }, week.days.map((x) => h("div", {},
            h("span", { class: "bar" + (x.day === d.today.day ? " today" : ""), style: `height:${(x.minutes / max) * 90}%`, title: minutes(x.minutes) }),
            h("small", {}, DAYS[new Date(x.day + "T12:00:00").getDay()].slice(0, 1))))) : null),
        ...(week.days.at(-1)?.apps || []).slice(0, 3).map((a) => row(h("div", { class: "grow" }, a.name), h("div", { class: "value" }, minutes(a.minutes)))),
        row(h("div", { class: "grow" }, "Give Extra Time Today"), h("select", {
          onchange: attempt("Couldn't Give Extra Time", async (e) => {
            const pick = e.target;
            if (!pick.value) return;
            try { await api("POST", `/v1/children/${id}/bonus`, { minutes: Number(pick.value) }); } finally { pick.value = ""; }
            childPage(id);
          }),
        }, h("option", { value: "" }, "Choose…"), [15, 30, 60, 120].map((m) => h("option", { value: m }, minutes(m))))),
      ], hasIPhone ? `Screen time is counted on Android phones. For iPhones, see Apple's Screen Time on your own iPhone (Settings › Screen Time › ${c.name}).` : null),
      section("Phones", [
        ...(c.devices || []).map((dev) => row(
          h("div", { class: "grow" }, h("div", {}, dev.name), h("div", { class: "sub" }, [`Seen ${ago(dev.lastSeen)}`,
            dev.status?.battery != null ? `${Math.round(dev.status.battery * 100)}% battery` : null,
            dev.status?.keyboardUsedAt ? `Keyboard used ${ago(dev.status.keyboardUsedAt)}` : null,
            ...Object.entries(dev.status?.protections || {}).filter(([, v]) => !v).map(([k]) => PROTECTION_OFF[k] || `${k} off`)].filter(Boolean).join(" · "))),
          dev.platform === "android" ? h("button", { class: "btn small secondary", onclick: attempt(`Couldn't ${dev.locked ? "Unlock" : "Lock"} the Phone`, async () => { await api("POST", `/v1/devices/${dev.id}/lock`, { locked: !dev.locked }); dev.locked = !dev.locked; draw(); }) }, dev.locked ? "Unlock" : "Lock") : null,
          h("button", { class: "btn small secondary", onclick: attempt("Couldn't Play a Sound", async (e) => { const b = e.currentTarget; await api("POST", `/v1/devices/${dev.id}/commands`, { kind: "ring" }); b.textContent = "Sent"; }) }, "Play Sound"),
          h("button", { class: "btn small secondary destructive", onclick: attempt("Couldn't Unlink the Phone", async () => {
            if (await confirmDestructive(`Unlink ${dev.name}?`, `ReThink stops looking after this phone for ${c.name}. You can link it again later with a new code.`, "Unlink")) { await api("DELETE", `/v1/devices/${dev.id}`); childPage(id); }
          }) }, "Unlink"))),
        buttonRow("Add Phone", () => open(() => linkPage(c)), false, "plus"),
      ]),
      d.requests.length ? section("Requests", requestRows(d.requests.map((r) => ({ ...r, childName: c.name })))) : null,
      section("Daily Limits", [
        row(icon("hourglass"), h("div", { class: "grow" }, "Daily Limits"), toggle(st.enabled, set((v) => { st.enabled = v; draw(); }))),
        ...(st.enabled ? DAYS.map((day, i) => row(h("div", { class: "grow" }, day), h("select", { onchange: (e) => { st.dailyMinutes[i] = e.target.value === "" ? null : Number(e.target.value); save(); } },
          h("option", { value: "", selected: st.dailyMinutes[i] == null }, "No limit"),
          Array.from({ length: 40 }, (_, k) => (k + 1) * 15).map((m) => h("option", { value: m, selected: st.dailyMinutes[i] === m }, minutes(m)))))) : []),
      ], "How long the phones can be used each day. Always-allowed apps don't count."),
      scheduleSection("Downtime", "moon", st.downtime, save, draw, "At bedtime, only always-allowed apps and calls work."),
      scheduleSection("School Time", "book-open", st.schoolTime, save, draw, "During lessons, only always-allowed apps work."),
      section("Apps", [
        row(icon("hand"), h("div", { class: "grow" }, "Approve New Apps"), toggle(p.apps.approveNew, set((v) => { p.apps.approveNew = v; }))),
        linkRow(async () => { apps = apps || (await api("GET", `/v1/children/${id}/apps`)).apps; open(() => appsPage(c, p, apps, save)); },
          icon("layout-grid"), h("div", { class: "grow" }, "App Limits & Blocking"),
          h("div", { class: "value" }, [count(Object.keys(p.apps.limits).length, "limit"), count(p.apps.blocked.length, "blocked", "blocked")].join(" · "))),
      ], hasIPhone ? "Enforced on Android phones. On iPhone, Apple only lets its own Screen Time limit apps." : null),
      section("Websites", [
        row(icon("shield"), h("div", { class: "grow" }, "Block Adult Websites"), toggle(p.web.blockAdult, set((v) => { p.web.blockAdult = v; }))),
        row(icon("globe"), h("div", { class: "grow" }, "SafeSearch"), toggle(p.web.safeSearch, set((v) => { p.web.safeSearch = v; }))),
        row(icon("check"), h("div", { class: "grow" }, "Only Allowed Websites"), toggle(p.web.allowListOnly, set((v) => { p.web.allowListOnly = v; draw(); }))),
        hostRow(p.web.allowListOnly ? "Allowed" : "Always Allow", p.web.allowed, save, draw),
        p.web.allowListOnly ? null : hostRow("Never Allow", p.web.blocked, save, draw),
      ].filter(Boolean)),
      section("ReThink Keyboard", [
        row(icon("triangle-alert"), h("div", { class: "grow" }, "Hurtful Message Alerts"), toggle(p.keyboard.alerts, set((v) => { p.keyboard.alerts = v; }))),
        row(icon("message-square"), h("div", { class: "grow" }, "Include the Message"), toggle(p.keyboard.shareText, set((v) => { p.keyboard.shareText = v; }))),
        row(icon("heart"), h("div", { class: "grow" }, "Wellbeing Alerts"), toggle(p.keyboard.wellbeing, set((v) => { p.keyboard.wellbeing = v; }))),
      ], "You're told when a message ReThink warned about is sent anyway, or a message suggests your child is struggling."),
      section("Location", [
        row(icon("navigation"), h("div", { class: "grow" }, "Share Location"), toggle(p.location.enabled, set((v) => { p.location.enabled = v; draw(); }))),
        p.location.enabled ? (d.location
          ? row(h("div", { class: "grow" }, h("div", {}, `${d.location.deviceName || "Phone"} · ${ago(d.location.at)}`),
            h("div", { class: "sub" }, `${d.location.lat.toFixed(5)}, ${d.location.lon.toFixed(5)} (within ${Math.round(d.location.accuracy || 0)} m)`)),
          h("a", { href: `https://maps.apple.com/?ll=${d.location.lat},${d.location.lon}&q=${encodeURIComponent(c.name)}`, target: "_blank", rel: "noopener noreferrer" }, "Map"))
          : row(h("div", { class: "notice" }, `No location yet. ${c.name}'s phone will ask them to allow it.`))) : null,
      ].filter(Boolean), `${c.name} is asked before their phone shares its location, and can see that it's on.`),
      section(null, [linkRow(() => open(() => alertsPage(id)), icon("bell"), h("div", { class: "grow" }, "Alerts"),
        h("div", { class: "value" }, String(state.alerts.filter((a) => a.childId === id && a.level !== "info").length)))]),
      hasIPhone ? section("Limits on iPhone", [row(h("div", { class: "notice" },
        "On your iPhone: Settings › Screen Time › ", c.name, ". Set Downtime, App Limits and Always Allowed, and in Content & Privacy Restrictions limit adult websites. An iPhone can't lock a keyboard in place, so you're told if ", c.name, " types with another keyboard or ReThink Keyboard isn't used for a day. ",
        h("a", { href: "https://support.apple.com/108806", target: "_blank", rel: "noopener noreferrer" }, "Apple's guide")))]) : null,
      section(null, [buttonRow(`Remove ${c.name}`, attempt(`Couldn't Remove ${c.name}`, async () => {
        if (await confirmDestructive(`Remove ${c.name}?`, "This unlinks their phones and deletes their alerts, screen time and locations.", "Remove")) { await api("DELETE", `/v1/children/${id}`); close(); }
      }), true)]));
  };
  draw();
}

function scheduleSection(title, symbol, s, save, draw, footer) {
  const time = (key) => h("input", { type: "time", value: s[key], style: "border:0;background:none;color:inherit", onchange: (e) => { s[key] = e.target.value; save(); } });
  return section(title, [
    row(icon(symbol), h("div", { class: "grow" }, title), toggle(s.enabled, (v) => { s.enabled = v; save(); draw(); })),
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
    const yesterday = new Date(); yesterday.setDate(yesterday.getDate() - 1);
    const label = d.toDateString() === new Date().toDateString() ? "Today" : d.toDateString() === yesterday.toDateString() ? "Yesterday"
      : d.toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric" });
    if (groups.at(-1)?.label === label) groups.at(-1).items.push(a); else groups.push({ label, items: [a] });
  }
  const page = h("div", { class: childId ? "" : "top" }, childId ? nav("", () => open(() => childPage(childId))) : null, h("h1", { class: "large" }, "Alerts"),
    list.length ? groups.map((g) => section(g.label, g.items.map((a) => row(
      icon(a.level === "wellbeing" ? "heart" : a.level === "info" ? "shield" : "triangle-alert"),
      h("div", { class: "grow" },
        h("div", { style: "display:flex;gap:8px" }, h("strong", { class: "grow" }, a.childName || "ReThink"), h("span", { class: "notice" }, new Date(a.occurredAt || a.receivedAt).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }))),
        h("div", {}, a.message),
        h("div", { class: "sub" }, [a.level === "wellbeing" ? "May be struggling" : a.level === "info" ? "Notice" : "Sent after a warning", a.deviceName].filter(Boolean).join(" · "))),
      h("button", { class: "btn small secondary", onclick: attempt("Couldn't Delete the Alert", async () => { await api("DELETE", `/v1/alerts/${a.id}`); state.alerts = state.alerts.filter((x) => x.id !== a.id); childId ? alertsPage(childId) : render(); }) }, "Delete")))))
      : section(null, [row(h("div", { class: "notice" }, "No alerts. You'll see a message here if a hurtful one is sent, or one suggests your child is struggling."))]));
  if (childId) { show(page); return; }
  return page;
}

function settingsPage() {
  const f = state.family;
  const err = errorBox();
  const inviteBox = h("div", { class: "row", hidden: true, style: "display:block" });
  return h("div", { class: "top" }, h("h1", { class: "large" }, "Settings"),
    f ? section(null, [row(avatar(f.me.name, 56), h("div", { class: "grow" }, h("div", { style: "font-weight:600;font-size:20px" }, f.me.name), h("div", { class: "sub" }, f.me.email))),
      buttonRow("Change Password", changePasswordDialog)]) : null,
    section(f?.family?.name || "Family", [
      ...(f?.parents || []).map((p) => row(h("div", { class: "grow" }, p.id === f.me?.id ? `${p.name} (You)` : p.name), h("div", { class: "value" }, p.role === "organiser" ? "Organiser" : "Parent"))),
      buttonRow("Invite a Parent", async () => {
        const r = await api("POST", "/v1/family/invites");
        inviteBox.hidden = false;
        inviteBox.replaceChildren(h("div", { class: "key" }, r.code),
          h("p", { class: "notice", style: "text-align:center;margin:0 16px 12px" }, "They create a ReThink account, then enter this code under Settings › Join a Family. It works once, for 7 days."));
      }, false, "plus"),
      inviteBox,
      buttonRow("Join a Family", joinDialog, false, "users"),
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
