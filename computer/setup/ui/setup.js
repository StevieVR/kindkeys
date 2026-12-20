// ReThink Setup's window: asks the program what's on this computer, then says what it will do, installs (a thin line
// fills as it goes), and offers to open ReThink. The program (src/main.rs) does the installing.
const invoke = (cmd, args) => window.__TAURI__.core.invoke(cmd, args);

const $ = (id) => document.getElementById(id);
let busy = false;
let info = { version: "", state: "new", installed: null };

function button(label, kind, onclick) {
  const b = document.createElement("button");
  b.type = "button";
  b.className = `button ${kind}`;
  b.textContent = label;
  b.addEventListener("click", onclick);
  return b;
}

/** Says what's happening, with these buttons under it. */
function say(text, buttons = [], error = false) {
  $("status").textContent = text;
  $("status").classList.toggle("error", error);
  $("actions").replaceChildren(...buttons);
}

/** Fills the line to this share (0 to 1); null hides it. */
function fill(share) {
  $("line").hidden = share === null;
  $("line").firstElementChild.style.transform = `scaleX(${share ?? 0})`;
  $("line").setAttribute("aria-valuenow", String(Math.round((share ?? 0) * 100)));
}

function welcome() {
  const { version, state, installed } = info;
  fill(null);
  if (state === "same") return say("Already installed", [button("Open ReThink", "main", open), button("Reinstall", "other", install)]);
  if (state === "newer") return say(`A newer version (${installed}) is installed`, [button("Open ReThink", "main", open), button("Close", "other", quit)]);
  if (state === "update") return say(`Version ${installed} is installed · Update to ${version}`, [button("Update", "main", install)]);
  return say("Ready to install", [button("Install", "main", install)]);
}

async function install() {
  if (busy) return;
  busy = true;
  $("close").disabled = true;
  say(info.state === "update" ? "Updating…" : "Installing…");
  // The installer runs quietly and doesn't say how far it is, so the line eases towards the end while it works (most
  // of the way in a few seconds), then fills when it's done.
  const start = performance.now();
  const timer = setInterval(() => fill(0.9 * (1 - Math.exp(-(performance.now() - start) / 2200))), 120);
  fill(0);
  const [result] = await Promise.allSettled([invoke("install"), new Promise((r) => setTimeout(r, 1500))]);
  clearInterval(timer);
  busy = false;
  $("close").disabled = false;
  if (result.status === "rejected") {
    fill(null);
    return say(String(result.reason), [button("Try Again", "main", install), button("Close", "other", quit)], true);
  }
  fill(1);
  await new Promise((r) => setTimeout(r, 350));
  fill(null);
  info = { ...info, state: "same", installed: info.version };
  say("Installed", [button("Open ReThink", "main", open), button("Close", "other", quit)]);
}

async function open() {
  try {
    await invoke("open_app");
  } catch (e) {
    say(String(e), [button("Close", "other", quit)], true);
  }
}

function quit() {
  if (!busy) invoke("quit");
}

async function start() {
  $("minimise").addEventListener("click", () => invoke("minimize"));
  $("close").addEventListener("click", quit);
  // The window moves when dragged anywhere but a button.
  addEventListener("mousedown", (e) => {
    if (e.button !== 0 || (e.target instanceof Element && e.target.closest("button"))) return;
    e.preventDefault();
    invoke("drag");
  });
  // Escape closes; Enter presses the main button (unless another button has the keyboard's focus).
  addEventListener("keydown", (e) => {
    if (e.key === "Escape") quit();
    if (e.key === "Enter" && !(document.activeElement instanceof HTMLButtonElement)) document.querySelector("#actions .main")?.click();
  });
  addEventListener("contextmenu", (e) => e.preventDefault());
  info = await invoke("info");
  welcome();
  invoke("ready"); // shows the window, now that it's drawn
}

start();
