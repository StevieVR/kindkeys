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

// Download: the main button is for the visitor's own kind of computer (Windows when it can't tell). On a phone or
// a tablet it stays as it is, and the list beside it has every kind.
(async () => {
  const button = document.getElementById("get-app");
  if (!button) return;
  const ua = navigator.userAgent;
  const hints = navigator.userAgentData;
  const platform = (hints?.platform || navigator.platform || "").toLowerCase();
  if (/iphone|ipad|android/i.test(ua) || hints?.mobile || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return;
  let key = "windows-x64";
  let label = "Download for Windows";
  if (platform.startsWith("mac") || /Macintosh/.test(ua)) [key, label] = ["mac-apple-silicon", "Download for Mac"];
  else if (platform.includes("linux") || /Linux|X11/.test(ua)) [key, label] = ["linux-x64-deb", "Download for Linux"];
  // Chrome and Edge say whether the computer is Arm or Intel (Safari doesn't: a Mac gets Apple silicon's, as most
  // are now, and Intel's is in the list).
  const arch = await hints?.getHighEntropyValues?.(["architecture"]).then((v) => v.architecture).catch(() => "");
  if (arch === "arm") key = { "windows-x64": "windows-arm64", "linux-x64-deb": "linux-arm64-deb" }[key] ?? key;
  if (arch === "x86" && key === "mac-apple-silicon") key = "mac-intel";
  button.href = `/download/${key}`;
  button.textContent = label;
  document.querySelector(`.platforms [data-os="${key.split("-")[0]}"]`)?.classList.add("mine");
})();
