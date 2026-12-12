// The website's theme: Light (the default), Dark, or Automatic (following the device). Chosen in Settings and
// kept in this browser. Loaded before the page is drawn, so it never shows the other theme first.
(() => {
  const dark = matchMedia("(prefers-color-scheme: dark)");
  const read = () => { try { return localStorage.getItem("theme") || "light"; } catch { return "light"; } };
  const apply = () => {
    const t = read();
    const on = t === "dark" || (t === "system" && dark.matches);
    document.documentElement.dataset.theme = on ? "dark" : "light";
    document.querySelector('meta[name="theme-color"]')?.setAttribute("content", on ? "#0e0e0e" : "#f4f5f7");
  };
  window.theme = {
    get: read,
    /** Switches to "light", "dark" or "system", crossfading the page where the browser can. */
    /** Returns a promise that settles once the crossfade has finished. */
    set(t) {
      try { localStorage.setItem("theme", t); } catch {}
      if (document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
        return document.startViewTransition(apply).finished.catch(() => {});
      }
      apply();
      return Promise.resolve();
    },
  };
  dark.addEventListener("change", apply);
  apply();
})();
