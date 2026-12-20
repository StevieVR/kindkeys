// The landing page's top bar: a hairline under it once the page scrolls under it (landing.css: .nav.scrolled).
(() => {
  const nav = document.querySelector(".nav");
  if (!nav) return;
  const onScroll = () => nav.classList.toggle("scrolled", window.scrollY > 8);
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();
})();

// The pictures' dark versions follow the website's theme (theme.js), which can be set apart from the device's in the
// dashboard's Settings: their media query is switched on or off to match.
(() => {
  const sources = [...document.querySelectorAll('source[media="(prefers-color-scheme: dark)"]')];
  const sync = () => {
    const dark = document.documentElement.dataset.theme === "dark";
    for (const source of sources) source.media = dark ? "all" : "not all";
  };
  new MutationObserver(sync).observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
  sync();
})();
