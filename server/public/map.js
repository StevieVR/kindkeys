// The live map: where each child's phone is, like a family locator. Used by the website (app.js) and, inside the
// Android parent app, by map.html (map-embed.js). Maps are OpenFreeMap's (OpenStreetMap data, free, no account or key), drawn by
// MapLibre (vendor/maplibre, BSD licence). Whoever shows it asks the server (POST /v1/family/live) every
// 10 seconds while it's on screen, which keeps the phones sending where they are, and passes the answer to set().
import * as maplibregl from "./vendor/maplibre/maplibre-gl.mjs";

const STYLES = { light: "https://tiles.openfreemap.org/styles/positron", dark: "https://tiles.openfreemap.org/styles/dark" };
/** A location newer than this is shown as live. */
const LIVE_MS = 45_000;
const SVG = "http://www.w3.org/2000/svg";

const el = (tag, attrs = {}, ...kids) => {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k.startsWith("on")) e.addEventListener(k.slice(2), v); else e.setAttribute(k, v === true ? "" : v);
  }
  for (const k of kids.flat()) if (k != null && k !== false) e.append(k);
  return e;
};

/** "just now", "4 min ago", "2 hr ago", "Tuesday". */
export function ago(ms) {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 45) return "just now";
  const m = Math.round(s / 60);
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 24) return `${h} hr ago`;
  const d = new Date(Date.now() - ms);
  return d.toLocaleDateString(undefined, { weekday: "long" });
}

/** A circle of [metres] around a point, for how sure the phone is of where it is. */
function circle(lon, lat, metres, steps = 48) {
  const pts = [];
  const dLat = metres / 111_320, dLon = metres / (111_320 * Math.cos((lat * Math.PI) / 180));
  for (let i = 0; i <= steps; i++) {
    const a = (i / steps) * 2 * Math.PI;
    pts.push([lon + dLon * Math.cos(a), lat + dLat * Math.sin(a)]);
  }
  return { type: "Feature", properties: {}, geometry: { type: "Polygon", coordinates: [pts] } };
}

/** The default contact picture: a white silhouette on grey (as everywhere else in ReThink). */
function silhouette() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 100 100");
  svg.innerHTML = '<circle cx="50" cy="40" r="18" fill="#fff"/><ellipse cx="50" cy="96" rx="35" ry="31" fill="#fff"/>';
  return svg;
}

/**
 * Makes the map in [host]. opts.dark: the dark map; opts.photo(child): a picture's address (or a promise of one),
 * or null for the default picture. Returns { set(answer, more), focus(childId), destroy() }; more, the first time:
 * { pin: { lat, lon, at, title, sos } } marks a place (where SOS was pressed, say) and starts there,
 * { focus: childId } starts at that child.
 */
export function liveMap(host, opts = {}) {
  host.classList.add("livemap");
  const canvas = el("div", { class: "livemap-canvas" });
  const list = el("div", { class: "livemap-list", role: "list" });
  host.replaceChildren(canvas, list);
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const map = new maplibregl.Map({
    container: canvas, style: STYLES[opts.dark ? "dark" : "light"], center: [-2.5, 54], zoom: 4.6,
    attributionControl: false, dragRotate: false, pitchWithRotate: false, touchPitch: false, maxZoom: 18,
  });
  map.touchZoomRotate.disableRotation();
  map.keyboard.disableRotation();
  map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right");
  // The map's credits (OpenStreetMap's licence asks for them): bottom right, or top left on a phone, where the
  // list of children covers the bottom.
  const narrow = matchMedia("(max-width: 700px)").matches;
  map.addControl(new maplibregl.AttributionControl({ compact: true }), narrow ? "top-left" : "bottom-right");

  const markers = new Map(); // phone id -> { marker, el, lngLat }
  const placeMarkers = [];
  let pinMarker = null, data = null, pin = null, fitted = false, focused = null, ready = false;

  // How sure each phone is of where it is, and the parent's places, as soft circles under the pictures.
  const shapes = { accuracy: [], places: [] };
  function drawShapes() {
    if (!ready) return;
    for (const [name, features] of Object.entries(shapes)) {
      const fc = { type: "FeatureCollection", features };
      if (map.getSource(name)) map.getSource(name).setData(fc);
      else map.addSource(name, { type: "geojson", data: fc });
    }
    const ink = opts.dark ? "#f3f4f6" : "#111111";
    if (!map.getLayer("places-fill")) {
      map.addLayer({ id: "places-fill", type: "fill", source: "places", paint: { "fill-color": ink, "fill-opacity": 0.05 } });
      map.addLayer({ id: "places-line", type: "line", source: "places", paint: { "line-color": ink, "line-opacity": 0.35, "line-width": 1.5, "line-dasharray": [2, 2] } });
      map.addLayer({ id: "accuracy-fill", type: "fill", source: "accuracy", paint: { "fill-color": ink, "fill-opacity": 0.08 } });
      map.addLayer({ id: "accuracy-line", type: "line", source: "accuracy", paint: { "line-color": ink, "line-opacity": 0.25, "line-width": 1 } });
    }
  }
  map.on("load", () => { ready = true; drawShapes(); });

  function avatar(child, size) {
    const a = el("div", { class: "livemap-avatar", style: `width:${size}px;height:${size}px` }, silhouette());
    const put = (src) => { if (src) a.replaceChildren(el("img", { src, alt: "" })); };
    const p = child.photo && opts.photo ? opts.photo(child) : null;
    if (p && typeof p.then === "function") p.then(put); else put(p);
    return a;
  }

  /** Slides a marker to its new place rather than jumping. */
  function glide(entry, to) {
    const from = entry.lngLat;
    entry.lngLat = to;
    if (!from || reduce) { entry.marker.setLngLat(to); return; }
    const start = performance.now(), d = 700;
    const step = (t) => {
      const k = Math.min(1, (t - start) / d), e = 1 - Math.pow(1 - k, 3);
      entry.marker.setLngLat([from[0] + (to[0] - from[0]) * e, from[1] + (to[1] - from[1]) * e]);
      if (k < 1 && entry.lngLat === to) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }

  /** Each child's newest location (from whichever of their phones has the newest). */
  function newest(child) {
    let best = null;
    for (const d of child.devices || []) if (d.location && (!best || d.location.at > best.location.at)) best = d;
    return best;
  }

  function status(child, now) {
    if (!child.devices?.length) return { text: "No phone linked" };
    if (!child.sharing) return { text: "Location sharing is off" };
    const d = newest(child);
    if (!d) return { text: "Waiting for their phone…" };
    const age = now - d.location.at;
    const where = d.location.accuracy ? ` · within ${Math.round(d.location.accuracy)} m` : "";
    return age < LIVE_MS ? { text: `Live · ${d.name}${where}`, live: true } : { text: `${ago(age)} · ${d.name}${where}` };
  }

  function drawList() {
    const now = data?.now ?? Date.now();
    const rows = [];
    if (pin) {
      rows.push(el("button", { class: "livemap-row", type: "button", role: "listitem", onclick: () => fly([pin.lon, pin.lat], 16) },
        pin.sos ? el("div", { class: "livemap-sos-dot" }, "SOS") : el("div", { class: "livemap-dot-big" }),
        el("div", { class: "livemap-text" }, el("div", { class: "livemap-name" }, pin.title || "Here"),
          el("div", { class: "livemap-sub" }, pin.sos ? `Where they pressed SOS${pin.at ? ` · ${ago(now - pin.at)}` : ""}`
            : pin.at ? `Where it happened · ${ago(now - pin.at)}` : "A place you saved"))));
    }
    for (const child of data?.children ?? []) {
      const s = status(child, now), d = newest(child);
      rows.push(el("button", {
        class: "livemap-row" + (focused === child.id ? " on" : ""), type: "button", role: "listitem", disabled: !d || !child.sharing,
        onclick: () => focus(child.id),
      }, avatar(child, 40),
      el("div", { class: "livemap-text" }, el("div", { class: "livemap-name" }, child.name),
        el("div", { class: "livemap-sub" }, s.live ? el("span", { class: "livemap-live", "aria-hidden": "true" }) : null, s.text))));
    }
    if (!rows.length) rows.push(el("div", { class: "livemap-empty" }, "Add a child and link their phone to see them here."));
    list.replaceChildren(...rows);
  }

  function fly(center, zoom) {
    map.flyTo({ center, zoom: Math.max(map.getZoom(), zoom), duration: reduce ? 0 : 900, essential: true });
  }

  function focus(childId) {
    focused = childId;
    const child = data?.children?.find((c) => c.id === childId);
    const d = child && newest(child);
    if (d) fly([d.location.lon, d.location.lat], 16);
    drawList();
  }

  /** Room around the edges for the list of children: beside the map on a computer, under it on a phone. */
  function room() {
    const box = canvas.getBoundingClientRect(), l = list.getBoundingClientRect();
    const below = l.width > box.width * 0.7;
    const pad = { top: 60, bottom: 50, left: 60, right: 64 };
    if (below) pad.bottom += l.height; else pad.left += l.width;
    // A box too small for the padding asked for can't be fitted at all, so it's cut down to fit.
    if (pad.top + pad.bottom > box.height * 0.8) pad.bottom = Math.max(20, box.height * 0.8 - pad.top);
    if (pad.left + pad.right > box.width * 0.8) pad.left = Math.max(20, box.width * 0.8 - pad.right);
    return pad;
  }

  function fitAll() {
    const pts = [];
    for (const c of data?.children ?? []) if (c.sharing) for (const d of c.devices || []) if (d.location) pts.push([d.location.lon, d.location.lat]);
    if (pin) pts.push([pin.lon, pin.lat]);
    if (!pts.length) return false;
    if (pts.length === 1) map.jumpTo({ center: pts[0], zoom: 15 });
    else {
      const b = pts.reduce((b, p) => b.extend(p), new maplibregl.LngLatBounds(pts[0], pts[0]));
      map.fitBounds(b, { padding: room(), maxZoom: 15, duration: 0 });
    }
    return true;
  }

  function set(answer, more = {}) {
    data = answer;
    if (more.pin !== undefined) pin = more.pin;
    const now = data.now ?? Date.now();
    const seen = new Set();
    shapes.accuracy = [];
    shapes.places = [];
    for (const child of data.children ?? []) {
      for (const p of child.places ?? []) shapes.places.push(circle(p.lon, p.lat, p.radius));
      if (!child.sharing) continue;
      for (const d of child.devices ?? []) {
        if (!d.location) continue;
        const { lat, lon, accuracy, at } = d.location;
        seen.add(d.id);
        if (accuracy && accuracy > 15) shapes.accuracy.push(circle(lon, lat, Math.min(accuracy, 3000)));
        let m = markers.get(d.id);
        if (!m) {
          const pin = el("button", { class: "livemap-pin", type: "button", "aria-label": child.name, onclick: (e) => { e.stopPropagation(); focus(child.id); } },
            avatar(child, 44), el("span", { class: "livemap-tip" }));
          m = { el: pin, marker: new maplibregl.Marker({ element: pin, anchor: "bottom" }), lngLat: null };
          m.marker.setLngLat([lon, lat]).addTo(map);
          markers.set(d.id, m);
        }
        m.el.classList.toggle("live", now - at < LIVE_MS);
        m.el.classList.toggle("old", now - at > 30 * 60_000);
        m.el.title = `${child.name} · ${now - at < LIVE_MS ? "live" : ago(now - at)}`;
        glide(m, [lon, lat]);
      }
    }
    for (const [id, m] of markers) if (!seen.has(id)) { m.marker.remove(); markers.delete(id); }
    // The parent's places, labelled.
    for (const pm of placeMarkers.splice(0)) pm.remove();
    const named = new Set();
    for (const child of data.children ?? []) for (const p of child.places ?? []) {
      const key = `${p.name}|${p.lat.toFixed(4)}|${p.lon.toFixed(4)}`;
      if (named.has(key)) continue;
      named.add(key);
      // Under the point, so a child's picture standing on it doesn't cover its name.
      placeMarkers.push(new maplibregl.Marker({ element: el("div", { class: "livemap-place" }, p.name), anchor: "top", offset: [0, 8] }).setLngLat([p.lon, p.lat]).addTo(map));
    }
    if (pin && !pinMarker) {
      pinMarker = new maplibregl.Marker({
        element: pin.sos ? el("div", { class: "livemap-sos-pin", title: "Where SOS was pressed" }, "SOS") : el("div", { class: "livemap-dot-pin", title: pin.title || "" }),
        anchor: pin.sos ? "bottom" : "center",
      }).setLngLat([pin.lon, pin.lat]).addTo(map);
    }
    drawShapes();
    if (!fitted) {
      if (pin) { map.jumpTo({ center: [pin.lon, pin.lat], zoom: 15 }); fitted = true; }
      else if (more.focus) { fitted = true; const c = data.children?.find((x) => x.id === more.focus); const d = c && newest(c); if (d) { focused = c.id; map.jumpTo({ center: [d.location.lon, d.location.lat], zoom: 15 }); } else fitAll(); }
      else fitted = fitAll();
    }
    drawList();
  }

  return {
    set, focus, fitAll,
    resize: () => map.resize(),
    destroy: () => map.remove(),
  };
}
