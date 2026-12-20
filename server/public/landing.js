// The landing page's top: soft drifting shapes drawn in characters over the wash of colour. Where a shape is thick the
// characters are dense (#, %, @), at its edges light (., :, -), and in between there's nothing. They drift slowly,
// brighten and scramble under the mouse, and ripple where a finger taps. Still for anyone who asks for less motion;
// paused when it's off screen or the tab is hidden. Also: the top bar turns dark once the top is scrolled past.
(() => {
  const nav = document.querySelector(".nav");
  const hero = document.querySelector(".hero");
  const onScroll = () => nav && hero && nav.classList.toggle("dark", window.scrollY > hero.offsetHeight - 340);
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  const canvas = document.querySelector(".ascii");
  if (!canvas || !canvas.getContext || !hero) return;
  const ctx = canvas.getContext("2d");
  const RAMP = " .·:-=+*%#@";
  const WILD = "!/\\|<>{}[]()?*+=~^%$#@&";
  const MONO = 'ui-monospace, "SF Mono", "Cascadia Mono", "JetBrains Mono", Menlo, Consolas, monospace';
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  // The shapes: where each sits (as parts of the width and height), how big, and how it drifts.
  const BLOBS = [
    { x: 0.12, y: 0.30, r: 0.19, ax: 0.06, ay: 0.05, s: 0.11, p: 0.0 },
    { x: 0.88, y: 0.24, r: 0.18, ax: 0.05, ay: 0.06, s: 0.09, p: 1.7 },
    { x: 0.50, y: 0.80, r: 0.22, ax: 0.10, ay: 0.04, s: 0.07, p: 3.1 },
    { x: 0.04, y: 0.74, r: 0.13, ax: 0.04, ay: 0.06, s: 0.13, p: 4.4 },
    { x: 0.96, y: 0.70, r: 0.14, ax: 0.05, ay: 0.05, s: 0.10, p: 5.2 },
  ];

  let cols = 0, rows = 0, cw = 0, ch = 0, fs = 0, W = 0, H = 0, dpr = 1;
  let atlas = null, wild = null;
  const pointer = { x: -1e4, y: -1e4, on: 0, want: 0 };
  const taps = [];
  let running = false, visible = true, frame = 0, last = 0;
  const rand = (i, k) => { const s = Math.sin(i * 12.9898 + k * 78.233) * 43758.5453; return s - Math.floor(s); };

  // Each character drawn once, white, to copy from: much quicker than writing text thousands of times.
  function glyphs(chars) {
    const c = document.createElement("canvas");
    const gw = Math.ceil(cw * dpr);
    c.width = gw * chars.length; c.height = Math.ceil(ch * dpr);
    const g = c.getContext("2d");
    g.scale(dpr, dpr);
    g.font = `${fs}px ${MONO}`; g.textBaseline = "top"; g.fillStyle = "#fff";
    [...chars].forEach((k, i) => g.fillText(k, (i * gw) / dpr, (ch - fs) / 2));
    return c;
  }

  function layout() {
    const r = canvas.getBoundingClientRect();
    if (r.width < 10) return false;
    W = r.width; H = r.height;
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    fs = W < 600 ? 11 : 13;
    ctx.font = `${fs}px ${MONO}`;
    cw = Math.ceil((ctx.measureText("M").width || fs * 0.6) * 1.05);
    ch = Math.round(fs * 1.25);
    cols = Math.ceil(W / cw); rows = Math.ceil(H / ch);
    atlas = glyphs(RAMP); wild = glyphs(WILD);
    return true;
  }

  function draw(now) {
    const t = now / 1000;
    const moving = !still.matches;
    pointer.on += (pointer.want - pointer.on) * 0.12;
    ctx.clearRect(0, 0, W, H);
    for (let i = taps.length - 1; i >= 0; i--) if (t - taps[i].t > 1.6) taps.splice(i, 1);
    const tt = moving ? t : 0;
    const big = Math.max(W, H * 1.3);
    const blobs = BLOBS.map((b) => ({
      x: (b.x + Math.sin(tt * b.s + b.p) * b.ax) * W,
      y: (b.y + Math.cos(tt * b.s * 0.8 + b.p) * b.ay) * H,
      r2: (b.r * big) ** 2,
    }));
    const radius = Math.max(90, W * 0.11);
    const gw = Math.ceil(cw * dpr), gh = Math.ceil(ch * dpr);
    // The words sit in the middle: the characters keep clear of them.
    const midX = W / 2, midY = H * 0.36, clearW = Math.min(W * 0.36, 460), clearH = H * 0.3;

    for (let y = 0; y < rows; y++) {
      const cy = (y + 0.5) * ch;
      for (let x = 0; x < cols; x++) {
        const cx = (x + 0.5) * cw;
        let f = 0;
        for (const b of blobs) { const dx = cx - b.x, dy = cy - b.y; f += Math.exp(-(dx * dx + dy * dy) / b.r2); }
        const ex = (cx - midX) / clearW, ey = (cy - midY) / clearH;
        f *= Math.min(1, Math.max(0, Math.sqrt(ex * ex + ey * ey) - 0.55));
        // Soft shapes: dense characters in their middles thinning to dots at their edges, with slow ripples running
        // through them so they seem to flow.
        const flow = 0.82 + 0.18 * Math.sin(cx * 0.018 + cy * 0.011 - tt * 0.9);
        let v = Math.min(1, Math.max(0, (f * flow - 0.22) / 0.7));

        let near = 0;
        if (pointer.on > 0.01) {
          const d = Math.hypot(cx - pointer.x, cy - pointer.y);
          if (d < radius) near = (1 - d / radius) * pointer.on;
        }
        for (const tap of taps) {
          const ring = (t - tap.t) * W * 0.6, d = Math.hypot(cx - tap.x, cy - tap.y);
          const k = Math.max(0, 1 - Math.abs(d - ring) / 30) * (1 - (t - tap.t) / 1.6);
          if (k > near) near = k;
        }
        const i = y * cols + x;
        if (near > 0.12 && moving) {
          const k = Math.floor(rand(i, Math.floor(t * 12)) * WILD.length);
          ctx.globalAlpha = Math.min(0.75, 0.15 + near * 0.55);
          ctx.drawImage(wild, k * gw, 0, gw, gh, x * cw, y * ch, gw / dpr, gh / dpr);
          continue;
        }
        if (v < 0.04) continue;
        // A little unevenness, so it reads as characters rather than a smooth picture.
        v = Math.min(1, v + (rand(i, 3) - 0.5) * 0.12);
        const k = Math.max(1, Math.min(RAMP.length - 1, Math.round(v * (RAMP.length - 1))));
        ctx.globalAlpha = 0.35 + v * 0.55;
        ctx.drawImage(atlas, k * gw, 0, gw, gh, x * cw, y * ch, gw / dpr, gh / dpr);
      }
    }
    ctx.globalAlpha = 1;
  }

  function loop(now) {
    if (!running) return;
    frame = requestAnimationFrame(loop);
    if (now - last < 40) return; // about 25 a second is plenty for drifting characters
    last = now;
    draw(now);
  }
  function update() {
    const go = visible && !document.hidden && !still.matches;
    if (go && !running) { running = true; last = 0; frame = requestAnimationFrame(loop); }
    if (!go && running) { running = false; cancelAnimationFrame(frame); }
    if (!go) draw(performance.now()); // a still picture
  }

  const at = (e) => { const r = canvas.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
  hero.addEventListener("pointermove", (e) => {
    if (e.pointerType === "touch") return;
    const p = at(e); pointer.x = p.x; pointer.y = p.y; pointer.want = 1;
  });
  hero.addEventListener("pointerleave", () => { pointer.want = 0; });
  hero.addEventListener("pointerdown", (e) => {
    if (e.target.closest("a, button")) return;
    const p = at(e); taps.push({ x: p.x, y: p.y, t: performance.now() / 1000 });
  });

  if ("IntersectionObserver" in window) {
    new IntersectionObserver((list) => { visible = list[0].isIntersecting; update(); }).observe(canvas);
  }
  document.addEventListener("visibilitychange", update);
  still.addEventListener?.("change", update);
  let resizing = 0, width = 0;
  window.addEventListener("resize", () => {
    cancelAnimationFrame(resizing);
    resizing = requestAnimationFrame(() => {
      // Phones resize as their address bar comes and goes: only a new width means drawing afresh.
      const w = canvas.getBoundingClientRect().width;
      if (w === width) return;
      width = w;
      if (layout()) update();
    });
  });
  const begin = () => { width = canvas.getBoundingClientRect().width; if (layout()) update(); };
  if (document.fonts?.ready) document.fonts.ready.then(begin); else begin();
})();
