// The live map: where each child's phone is, like a family locator. Used by the website (app.js) and, inside the
// Android parent app, by map.html (map-embed.js). Maps are OpenFreeMap's (OpenStreetMap data, free, no account or key), drawn by
// MapLibre (vendor/maplibre, BSD licence) in softer colours of our own (TINTS). Whoever shows it asks the server (POST /v1/family/live) every
// 10 seconds while it's on screen, which keeps the phones sending where they are, and passes the answer to set().
import * as maplibregl from "./vendor/maplibre/maplibre-gl.mjs";

const STYLES = { light: "https://tiles.openfreemap.org/styles/positron", dark: "https://tiles.openfreemap.org/styles/dark" };
/**
 * Softer colours over those plain grey maps, like Apple Maps: warm light land, pale green parks, light blue water,
 * white streets and pale yellow motorways; in the dark, the same hues kept low.
 */
const TINTS = {
  light: {
    background: { "background-color": "#f3f1ec" },
    landuse_residential: { "fill-color": "#eceae4" },
    park: { "fill-color": "#d5eac7" },
    landcover_wood: { "fill-color": "#cde5bf" },
    water: { "fill-color": "#a9d3f1" },
    waterway: { "line-color": "#a9d3f1" },
    building: { "fill-color": "#e5e2dc", "fill-outline-color": "#d9d5ce" },
    highway_path: { "line-color": "#e2dfd8" },
    highway_minor: { "line-color": "#ffffff" },
    highway_major_casing: { "line-color": "#dcd8cf" },
    highway_major_inner: { "line-color": "#ffffff" },
    highway_major_subtle: { "line-color": "#e2ded5" },
    highway_motorway_casing: { "line-color": "#e8c46c" },
    highway_motorway_inner: { "line-color": "#fbe19c" },
    highway_motorway_subtle: { "line-color": "#f1d68e" },
    highway_motorway_bridge_casing: { "line-color": "#e8c46c" },
    highway_motorway_bridge_inner: { "line-color": "#fbe19c" },
    tunnel_motorway_casing: { "line-color": "#ecd8a6" },
    tunnel_motorway_inner: { "line-color": "#fcefcd" },
    water_name_point_label: { "text-color": "#4a7cae" },
    water_name_line_label: { "text-color": "#4a7cae" },
  },
  dark: {
    background: { "background-color": "#1d1e21" },
    landuse_residential: { "fill-color": "#222326" },
    landuse_park: { "fill-color": "#1f2b22" },
    landcover_wood: { "fill-color": "#1f2b22" },
    water: { "fill-color": "#1b2c3e" },
    waterway: { "line-color": "#1b2c3e" },
    building: { "fill-color": "#2a2b2f", "fill-outline-color": "#323338" },
    highway_path: { "line-color": "#2b2c30" },
    highway_minor: { "line-color": "#323338" },
    highway_major_casing: { "line-color": "#3c3d42" },
    highway_major_inner: { "line-color": "#38393e" },
    highway_major_subtle: { "line-color": "#303136" },
    highway_motorway_casing: { "line-color": "#5c4f33" },
    highway_motorway_inner: { "line-color": "#4d4430" },
    highway_motorway_subtle: { "line-color": "#3d372a" },
  },
};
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

/** Material Symbols "near_me" (Google, Apache License 2.0): the locate button's arrow. */
function arrow() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 -960 960 960");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = '<path d="M516-120 402-402 120-516v-56l720-268-268 720h-56Zm26-148 162-436-436 162 196 78 78 196Zm-78-196Z"/>';
  return svg;
}

/**
 * The map's credit, which OpenStreetMap's licence asks for: shown at first, then folded into a small (i) after five
 * seconds or as soon as the map is moved, as OpenStreetMap's attribution guidelines allow. Tapping the (i) shows it again.
 */
function credit(map) {
  const box = el("div", { class: "maplibregl-ctrl livemap-credit open" },
    el("button", { type: "button", class: "livemap-credit-i", "aria-label": "Map credits", title: "Map credits", onclick: () => box.classList.toggle("open") }, "i"),
    el("span", { class: "livemap-credit-text" },
      el("a", { href: "https://openmaptiles.org/", target: "_blank", rel: "noopener" }, "© OpenMapTiles"), " ",
      el("a", { href: "https://www.openstreetmap.org/copyright", target: "_blank", rel: "noopener" }, "© OpenStreetMap")));
  const fold = () => box.classList.remove("open");
  let timer;
  return {
    onAdd() {
      timer = setTimeout(fold, 5000);
      for (const ev of ["dragstart", "zoomstart", "click"]) map.on(ev, (e) => { if (e.originalEvent) fold(); });
      return box;
    },
    onRemove() { clearTimeout(timer); box.remove(); },
  };
}

/**
 * Makes the map in [host]. opts.dark: the dark map; opts.photo(child): a picture's address (or a promise of one),
 * or null for the default picture; opts.notice(text): tells the parent something (why their location can't be shown);
 * opts.locate(): finds the parent some other way than the browser (the Android app does, then calls me()).
 * Returns { set(answer, more), focus(childId), me(position), centerOnMe(), destroy() }; more, the first time:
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
  const locateButton = el("button", { class: "livemap-locate", type: "button", title: "Show Where You Are", "aria-label": "Show where you are", onclick: () => locate() }, arrow());
  map.addControl({ onAdd: () => el("div", { class: "maplibregl-ctrl maplibregl-ctrl-group" }, locateButton), onRemove() {} }, "top-right");
  // The credit: bottom right, or top left on a phone, where the list of children covers the bottom.
  const narrow = matchMedia("(max-width: 700px)").matches;
  map.addControl(credit(map), narrow ? "top-left" : "bottom-right");
  // Softer colours, before anything's drawn.
  map.on("style.load", () => {
    for (const [id, paint] of Object.entries(TINTS[opts.dark ? "dark" : "light"])) {
      if (map.getLayer(id)) for (const [k, v] of Object.entries(paint)) map.setPaintProperty(id, k, v);
    }
  });

  const markers = new Map(); // phone id -> { marker, el, lngLat }
  const placeMarkers = [];
  let pinMarker = null, data = null, pin = null, fitted = false, focused = null, ready = false;

  // How sure each phone is of where it is, and the parent's places, as soft circles under the pictures.
  const shapes = { accuracy: [], places: [], me: [] };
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
      map.addLayer({ id: "me-fill", type: "fill", source: "me", paint: { "fill-color": "#0a84ff", "fill-opacity": 0.12 } });
      map.addLayer({ id: "me-line", type: "line", source: "me", paint: { "line-color": "#0a84ff", "line-opacity": 0.3, "line-width": 1 } });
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

  // Where the parent is: a blue dot, as in Apple and Google Maps. On the website it shows by itself once the
  // browser allows this site the location, otherwise after the locate button; it stays on this screen, never sent.
  let me = null, meMarker = null, watch = null;
  function showMe(pos) {
    me = pos && Number.isFinite(pos.lat) && Number.isFinite(pos.lon) ? pos : null;
    locateButton.classList.toggle("on", !!me);
    if (!me) { meMarker?.remove(); meMarker = null; shapes.me = []; drawShapes(); return; }
    if (!meMarker) {
      const dot = el("div", { class: "livemap-me", role: "img", "aria-label": "You", title: "You" });
      meMarker = new maplibregl.Marker({ element: dot, anchor: "center" }).setLngLat([me.lon, me.lat]).addTo(map);
    } else meMarker.setLngLat([me.lon, me.lat]);
    shapes.me = me.accuracy > 20 ? [circle(me.lon, me.lat, Math.min(me.accuracy, 2000))] : [];
    drawShapes();
  }
  const centerOnMe = () => { if (me) fly([me.lon, me.lat], 16); };

  /** Follows the browser's idea of where the parent is; [then] runs once the first position arrives. */
  function follow(then) {
    if (!navigator.geolocation) { opts.notice?.("This browser can't show where you are."); return; }
    if (watch != null) { then?.(); return; }
    let first = true;
    watch = navigator.geolocation.watchPosition((p) => {
      showMe({ lat: p.coords.latitude, lon: p.coords.longitude, accuracy: p.coords.accuracy });
      if (first) { first = false; then?.(); }
    }, (e) => {
      navigator.geolocation.clearWatch(watch);
      watch = null;
      if (!then) return; // quietly, when nobody asked
      opts.notice?.(e.code === e.PERMISSION_DENIED
        ? "Your browser isn't letting ReThink see where you are. You can allow it in this site's settings."
        : "Couldn't find where you are. Try again in a moment.");
    }, { enableHighAccuracy: true, maximumAge: 10_000, timeout: 20_000 });
  }

  function locate() {
    if (me) return centerOnMe();
    if (opts.locate) return opts.locate();
    follow(centerOnMe);
  }
  if (!opts.locate) navigator.permissions?.query({ name: "geolocation" }).then((s) => { if (s.state === "granted") follow(); }).catch(() => {});

  return {
    set, focus, fitAll, me: showMe, centerOnMe,
    resize: () => map.resize(),
    destroy: () => { if (watch != null) navigator.geolocation.clearWatch(watch); map.remove(); },
  };
}
