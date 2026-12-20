// The website's theme: Automatic (following the device, the default), Light or Dark. Chosen in Settings and
// kept in this browser. Loaded before the page is drawn, so it never shows the other theme first.
(() => {
  const dark = matchMedia("(prefers-color-scheme: dark)");
  const read = () => { try { return localStorage.getItem("theme") || "system"; } catch { return "system"; } };
  const apply = () => {
    const t = read();
    const on = t === "dark" || (t === "system" && dark.matches);
    document.documentElement.dataset.theme = on ? "dark" : "light";
    const bar = document.querySelector('meta[name="theme-color"]');
    bar?.setAttribute("content", on ? bar.dataset.dark || "#0e0e0e" : bar.dataset.light || "#f4f5f7");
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
  // JavaScript runs: the plain description in index.html (for readers that don't run it) stays hidden.
  document.documentElement.classList.add("js");
})();
