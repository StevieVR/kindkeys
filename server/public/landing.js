// The landing page's ReThink R, drawn in characters on a canvas: dense ones inside the letter, lighter ones at its
// edges, a faint dust of dots around it. Characters flicker now and then, a soft light sweeps across, and they scramble
// and brighten under the mouse (or where a finger taps). Still for anyone who asks for less motion; paused when it's
// off screen or the tab is hidden.
(() => {
  const canvas = document.querySelector(".ascii");
  if (!canvas || !canvas.getContext) return;
  const ctx = canvas.getContext("2d");
  const LOGO = new Path2D("M20 14H60.5A22.5 22.5 0 0 1 69.84 56.97L90 86H70L40.83 44H60.5A7.5 7.5 0 0 0 60.5 29H30.42L20 14ZM20 22.77L40 51.57V86H20Z");
  const BOX = { x: 20, y: 14, w: 70, h: 72 }; // the logo's own drawing box
  const FILL = "@#%&8$BWM";
  const EDGE = ".:-=+*#";
  const DUST = ".·:'`,";
  const WILD = "!/\\|<>{}[]()?*+=~^%$#@&";
  const MONO = 'ui-monospace, "SF Mono", "Cascadia Mono", "JetBrains Mono", Menlo, Consolas, monospace';
  const still = matchMedia("(prefers-reduced-motion: reduce)");

  let cols = 0, rows = 0, cw = 0, ch = 0, fs = 0, W = 0, H = 0;
  let cover = new Float32Array(0), seed = new Float32Array(0);
  const pointer = { x: -1e4, y: -1e4, on: 0, want: 0 };
  const taps = [];
  let running = false, visible = true, frame = 0, last = 0;

  // A steady random number for each cell, so each has its own flicker and dust.
  const rand = (i, k) => { const s = Math.sin(i * 12.9898 + k * 78.233) * 43758.5453; return s - Math.floor(s); };

  function layout() {
    const r = canvas.getBoundingClientRect();
    if (r.width < 10) return false;
    W = r.width; H = r.height;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    fs = Math.max(8, Math.min(13, W / 52));
    ctx.font = `${fs}px ${MONO}`;
    cw = ctx.measureText("M").width || fs * 0.6;
    ch = fs * 1.18;
    cols = Math.ceil(W / cw); rows = Math.ceil(H / ch);

    // How much of each cell the letter covers: drawn once, off screen, at the canvas's own size.
    const off = document.createElement("canvas");
    off.width = Math.ceil(W); off.height = Math.ceil(H);
    const o = off.getContext("2d", { willReadFrequently: true });
    const s = (H * 0.74) / BOX.h;
    o.setTransform(s, 0, 0, s, W / 2 - (BOX.x + BOX.w / 2) * s, H / 2 - (BOX.y + BOX.h / 2) * s);
    o.fill(LOGO);
    const px = o.getImageData(0, 0, off.width, off.height).data;
    cover = new Float32Array(cols * rows);
    seed = new Float32Array(cols * rows);
    const n = 3; // samples across and down each cell
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        let hit = 0;
        for (let sy = 0; sy < n; sy++) for (let sx = 0; sx < n; sx++) {
          const X = Math.floor((x + (sx + 0.5) / n) * cw), Y = Math.floor((y + (sy + 0.5) / n) * ch);
          if (X < off.width && Y < off.height && px[(Y * off.width + X) * 4 + 3] > 127) hit++;
        }
        const i = y * cols + x;
        cover[i] = hit / (n * n);
        seed[i] = rand(i, 1);
      }
    }
    return true;
  }

  function draw(now) {
    const t = now / 1000;
    const moving = !still.matches;
    pointer.on += (pointer.want - pointer.on) * 0.12;
    ctx.clearRect(0, 0, W, H);
    ctx.font = `${fs}px ${MONO}`;
    ctx.textBaseline = "top";
    ctx.fillStyle = "#f7f8f8";
    // The light: a soft diagonal band crossing every few seconds.
    const sweep = moving ? ((t * 0.16) % 1.6) - 0.3 : -1;
    const radius = Math.max(70, W * 0.16);
    for (let i = taps.length - 1; i >= 0; i--) if (t - taps[i].t > 1.4) taps.splice(i, 1);

    for (let y = 0; y < rows; y++) {
      const cy = (y + 0.5) * ch;
      for (let x = 0; x < cols; x++) {
        const i = y * cols + x;
        const c = cover[i], r = seed[i];
        const cx = (x + 0.5) * cw;
        let near = 0;
        if (pointer.on > 0.01) {
          const d = Math.hypot(cx - pointer.x, cy - pointer.y);
          if (d < radius) near = (1 - d / radius) * pointer.on;
        }
        for (const tap of taps) {
          const ring = (t - tap.t) * W * 0.9, d = Math.hypot(cx - tap.x, cy - tap.y);
          const k = Math.max(0, 1 - Math.abs(d - ring) / 26) * (1 - (t - tap.t) / 1.4);
          if (k > near) near = k;
        }
        const along = (cx / W + cy / H) / 2;
        const light = sweep > -1 ? Math.exp(-((along - sweep) ** 2) / 0.006) : 0;

        let glyph = "", alpha = 0;
        if (c > 0.04) {
          // Each cell keeps its character for a second or two, then picks another.
          const tick = moving ? Math.floor(t * (0.4 + r * 1.2) + r * 10) : 0;
          if (c > 0.66) glyph = FILL[Math.floor(rand(i, tick) * FILL.length)];
          else glyph = EDGE[Math.min(EDGE.length - 1, Math.floor(c * EDGE.length * 1.3))];
          alpha = 0.32 + c * 0.5 + light * 0.35;
        } else if (r < 0.16) {
          const wave = moving ? 0.5 + 0.5 * Math.sin(t * 0.8 + x * 0.21 + y * 0.13) : 0.5;
          glyph = DUST[Math.floor(rand(i, 2) * DUST.length)];
          alpha = 0.05 + wave * 0.07 + light * 0.12;
        }
        if (near > 0.08 && moving) {
          glyph = WILD[Math.floor(rand(i, Math.floor(t * 14)) * WILD.length)];
          alpha = Math.max(alpha, 0.15) + near * 0.65;
        }
        if (!glyph) continue;
        ctx.globalAlpha = Math.min(1, alpha);
        ctx.fillText(glyph, x * cw, y * ch);
      }
    }
    ctx.globalAlpha = 1;
  }

  function loop(now) {
    if (!running) return;
    frame = requestAnimationFrame(loop);
    if (now - last < 33) return; // about 30 a second is plenty for characters
    last = now;
    draw(now);
  }
  function update() {
    const go = visible && !document.hidden && !still.matches;
    if (go && !running) { running = true; last = 0; frame = requestAnimationFrame(loop); }
    if (!go && running) { running = false; cancelAnimationFrame(frame); }
    if (!go) draw(performance.now()); // a still picture
  }

  const area = canvas.closest(".hero") || canvas;
  const at = (e) => { const r = canvas.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
  area.addEventListener("pointermove", (e) => {
    if (e.pointerType === "touch") return;
    const p = at(e); pointer.x = p.x; pointer.y = p.y; pointer.want = 1;
  });
  area.addEventListener("pointerleave", () => { pointer.want = 0; });
  canvas.parentElement.addEventListener("pointerdown", (e) => {
    const p = at(e); taps.push({ x: p.x, y: p.y, t: performance.now() / 1000 });
  });

  if ("IntersectionObserver" in window) {
    new IntersectionObserver((list) => { visible = list[0].isIntersecting; update(); }).observe(canvas);
  }
  document.addEventListener("visibilitychange", update);
  still.addEventListener?.("change", update);
  let resizing = 0;
  window.addEventListener("resize", () => {
    cancelAnimationFrame(resizing);
    resizing = requestAnimationFrame(() => { if (layout()) update(); });
  });
  const begin = () => { if (layout()) update(); };
  if (document.fonts?.ready) document.fonts.ready.then(begin); else begin();
})();
