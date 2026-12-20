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

// Download: one button, for the visitor's own computer. Which system comes from the browser; Arm or Intel from
// Chrome and Edge's hints, the browser's own words (Firefox on Linux), or on a Mac its graphics (Apple silicon's can
// read ASTC textures, Intel Macs' can't); a .deb for Ubuntu, Debian and the like, an AppImage for other Linux. A phone
// or a tablet gets the list of every version instead.
const VERSIONS = {
  "windows-x64": ["windows", "Windows", "Windows 10 and 11 · Intel or AMD"],
  "windows-arm64": ["windows", "Windows", "Windows 11 · Arm"],
  "mac-apple-silicon": ["mac", "Mac", "macOS 11 or later · Apple silicon"],
  "mac-intel": ["mac", "Mac", "macOS 11 or later · Intel"],
  "linux-x64-deb": ["linux", "Linux", ".deb for Ubuntu and Debian · Intel or AMD"],
  "linux-x64-appimage": ["linux", "Linux", "AppImage · Intel or AMD"],
  "linux-arm64-deb": ["linux", "Linux", ".deb for Ubuntu and Debian · Arm"],
  "linux-arm64-appimage": ["linux", "Linux", "AppImage · Arm"],
};

/** On a Mac in Safari, which tells nothing else: Apple silicon if its graphics read ASTC textures. */
function appleSilicon() {
  try {
    const gl = document.createElement("canvas").getContext("webgl");
    if (!gl) return true;
    const info = gl.getExtension("WEBGL_debug_renderer_info");
    const renderer = info ? String(gl.getParameter(info.UNMASKED_RENDERER_WEBGL)) : "";
    if (/Apple M\d/i.test(renderer)) return true;
    if (/Intel|AMD|Radeon|NVIDIA/i.test(renderer)) return false;
    return (gl.getSupportedExtensions() ?? []).includes("WEBGL_compressed_texture_astc");
  } catch {
    return true;
  }
}

async function whichDownload() {
  const ua = navigator.userAgent;
  const hints = navigator.userAgentData;
  if (/iPhone|iPad|iPod|Android/i.test(ua) || hints?.mobile || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return null;
  const arch = await hints?.getHighEntropyValues?.(["architecture"]).then((v) => v.architecture).catch(() => "");
  const platform = (hints?.platform || navigator.platform || "").toLowerCase();
  if (platform.startsWith("win") || /Windows/.test(ua)) return arch === "arm" ? "windows-arm64" : "windows-x64";
  if (platform.startsWith("mac") || /Macintosh/.test(ua)) {
    if (arch === "arm") return "mac-apple-silicon";
    if (arch === "x86") return "mac-intel";
    return appleSilicon() ? "mac-apple-silicon" : "mac-intel";
  }
  if (/linux|cros/.test(platform) || /Linux|X11|CrOS/.test(ua)) {
    const arm = arch === "arm" || /aarch64|arm64|armv8/i.test(`${ua} ${navigator.platform}`);
    const other = /Fedora|Red Hat|CentOS|SUSE|Arch Linux|Manjaro|Gentoo|NixOS/i.test(ua);
    return `linux-${arm ? "arm64" : "x64"}-${other ? "appimage" : "deb"}`;
  }
  return null;
}

(async () => {
  const card = document.getElementById("get");
  if (!card) return;
  const key = await whichDownload();
  if (!key) {
    card.dataset.os = "none";
    document.getElementById("get-detail").textContent = "For Windows, Mac and Linux. Open this page on your computer to download it, or choose a version.";
    card.querySelector(".others").open = true;
    return;
  }
  const [os, name, detail] = VERSIONS[key];
  const button = document.getElementById("get-app");
  card.dataset.os = os;
  button.href = `/download/${key}`;
  document.getElementById("get-label").textContent = `Download for ${name}`;
  document.getElementById("get-detail").textContent = detail;
  // Its size, from the download's own answer.
  const res = await fetch(button.href, { method: "HEAD" }).catch(() => null);
  const size = Number(res?.ok && res.headers.get("Content-Length"));
  if (size > 0) document.getElementById("get-detail").textContent = `${detail} · ${Math.round(size / 1048576)} MB`;
})();

// Other versions opens with its list sliding down and each version arriving in turn, and closes by sliding back up.
// Nothing moves for anyone who asks for less motion.
(() => {
  const ease = "cubic-bezier(.2, .8, .2, 1)";
  for (const details of document.querySelectorAll("details.others")) {
    const list = details.querySelector("ul");
    let running = null;
    details.querySelector("summary").addEventListener("click", (e) => {
      if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
      e.preventDefault();
      // Where the list is now (part-way, if it's still moving), so a second click turns it round from there.
      const shown = details.open && list.getBoundingClientRect().height > 0;
      const now = shown
        ? { height: `${list.getBoundingClientRect().height}px`, paddingTop: getComputedStyle(list).paddingTop, opacity: getComputedStyle(list).opacity }
        : { height: "0px", paddingTop: "0px", opacity: 0 };
      const closing = details.open && !details.classList.contains("closing");
      running?.cancel();
      list.style.overflow = "hidden";
      const done = () => {
        list.style.overflow = "";
        details.classList.remove("opening", "closing");
        running = null;
      };
      // The list's height and its space above both go, together, so nothing is left to jump when it's closed.
      const gap = getComputedStyle(list).paddingTop;
      details.classList.remove("opening", "closing");
      if (closing) {
        details.classList.add("closing");
        running = list.animate(
          [now, { height: "0px", paddingTop: "0px", opacity: 0 }],
          // Held shut at the end (fill) until it's closed, so it never shows open again for a moment.
          { duration: 340, easing: "cubic-bezier(.4, 0, .2, 1)", fill: "forwards" },
        );
        running.onfinish = () => {
          details.open = false;
          running.cancel();
          done();
        };
        return;
      }
      details.classList.add("opening");
      const wasOpen = details.open;
      details.open = true;
      running = list.animate([now, { height: `${list.scrollHeight}px`, paddingTop: gap, opacity: 1 }], { duration: 420, easing: ease });
      running.onfinish = done;
      if (!wasOpen) [...list.children].forEach((item, i) => item.animate(
        [{ opacity: 0, transform: "translateY(8px)", filter: "blur(6px)" }, { opacity: 1, transform: "none", filter: "blur(0)" }],
        { duration: 520, delay: 60 + i * 35, easing: ease, fill: "backwards" },
      ));
    });
  }
})();
