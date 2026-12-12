// Cloudflare Turnstile for the ReThink apps: captcha.html?key=<site key>&theme=light|dark
// The answer goes to the app that opened this page (Android: window.ReThinkCheck; iPhone: the "check" message).
// So nothing of Cloudflare's box is cut off, the app is told its height too ("size"), and fits its frame to it.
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
    callback: (answer) => send("answer", answer),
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
