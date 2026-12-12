// Cloudflare Turnstile for the ReThink apps: captcha.html?key=<site key>&theme=light|dark
// The answer goes to the app that opened this page (Android: window.ReThinkCheck; iPhone: the "check" message).
// So nothing of Cloudflare's box is cut off when it shows, the app is told its height too ("size") and fits its frame to it.
function send(kind, value) {
  if (window.ReThinkCheck) window.ReThinkCheck.done(kind, value || "");
  else if (window.webkit?.messageHandlers?.check) window.webkit.messageHandlers.check.postMessage({ kind, value: value || "" });
}

window.rethinkCheck = () => {
  const q = new URLSearchParams(location.search);
  const theme = q.get("theme") === "dark" ? "dark" : "light";
  document.body.style.colorScheme = theme;
  window.turnstile.render("#check", {
    sitekey: q.get("key") || "",
    theme,
    size: "flexible",
    // Cloudflare's box stays hidden while it checks in the background; the app shows its own animation.
    // Only if Cloudflare wants a person to tick the box does it appear, and the app is told to show it.
    appearance: "interaction-only",
    callback: (answer) => send("answer", answer),
    "before-interactive-callback": () => send("show"),
    "unsupported-callback": () => send("show"),
    "error-callback": () => send("error"),
    "expired-callback": () => send("expired"),
  });
  const box = document.getElementById("check");
  let last = 0;
  new ResizeObserver(() => {
    const h = Math.ceil(box.getBoundingClientRect().height);
    if (h > 0 && h !== last) { last = h; send("size", String(h)); }
  }).observe(box);
};
