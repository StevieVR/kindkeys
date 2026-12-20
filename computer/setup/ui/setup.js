// ReThink Setup's window: asks the program what's on this computer, then shows one step at a time: install (or
// update), installing, ready, or what went wrong. The program (src/main.rs) does the installing.
const invoke = (cmd, args) => window.__TAURI__.core.invoke(cmd, args);
const reduced = matchMedia("(prefers-reduced-motion: reduce)");

function h(tag, props, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v);
  }
  el.append(...children.filter((c) => c != null));
  return el;
}

const button = (label, kind, onclick) => h("button", { class: `button ${kind}`, type: "button", onclick }, label);

let busy = false;
let info = { version: "", state: "new", installed: null };

/** Shows a step: its words out, the new ones in. */
async function show(...children) {
  const step = document.getElementById("step");
  if (step.childElementCount && !reduced.matches) {
    step.classList.add("leaving");
    await new Promise((r) => setTimeout(r, 160));
    step.classList.remove("leaving");
  }
  step.replaceChildren(...children);
}

function welcome() {
  document.body.classList.remove("done");
  const { version, state, installed } = info;
  if (state === "same") {
    return show(
      h("h1", {}, "ReThink is installed"),
      h("p", {}, `Version ${version} is already on this computer.`),
      h("div", { class: "actions" }, button("Open ReThink", "solid", open), button("Reinstall", "soft", install)),
    );
  }
  if (state === "newer") {
    return show(
      h("h1", {}, "A newer ReThink is installed"),
      h("p", {}, `Version ${installed} is already on this computer, so there's nothing to install.`),
      h("div", { class: "actions" }, button("Open ReThink", "solid", open), button("Close", "soft", quit)),
    );
  }
  const update = state === "update";
  return show(
    h("h1", {}, update ? "Update ReThink" : "Install ReThink"),
    h("p", {}, update
      ? `This updates ReThink from version ${installed} to ${version}. You'll stay signed in.`
      : "Your family's dashboard in its own window, and checks for your child's iPhone over your home Wi-Fi."),
    h("div", { class: "actions" }, button(update ? "Update" : "Install", "solid", install)),
    h("div", { class: "note" }, update ? "If ReThink is open, it closes while it updates." : `Version ${version} · For this Windows account only`),
  );
}

async function install() {
  if (busy) return;
  busy = true;
  document.getElementById("close").disabled = true;
  const bar = h("i");
  await show(
    h("h1", {}, info.state === "update" ? "Updating ReThink" : "Installing ReThink"),
    h("div", { class: "progress", role: "progressbar", "aria-label": "Progress" }, bar),
    h("p", {}, "This only takes a moment."),
  );
  // The installer runs quietly and doesn't say how far it is, so the bar eases towards the end while it works (most
  // of the way in a few seconds), then fills when it's done.
  const start = performance.now();
  let frame = 0;
  let filled = 0;
  const tick = (now) => {
    filled = 0.92 * (1 - Math.exp(-(now - start) / 2200));
    bar.style.transform = `scaleX(${filled})`;
    frame = requestAnimationFrame(tick);
  };
  frame = requestAnimationFrame(tick);
  const [result] = await Promise.allSettled([invoke("install"), new Promise((r) => setTimeout(r, 1400))]);
  cancelAnimationFrame(frame);
  busy = false;
  document.getElementById("close").disabled = false;
  if (result.status === "rejected") return failed(String(result.reason));
  bar.style.transition = "transform .35s cubic-bezier(.22, 1, .36, 1)";
  bar.style.transform = "scaleX(1)";
  await new Promise((r) => setTimeout(r, 420));
  info = { ...info, state: "same", installed: info.version };
  document.body.classList.add("done");
  return show(
    h("h1", {}, "ReThink is ready"),
    h("p", {}, "You'll find it in the Start menu and on your desktop."),
    h("div", { class: "actions" }, button("Open ReThink", "solid", open), button("Close", "soft", quit)),
  );
}

function failed(message) {
  return show(
    h("h1", {}, "ReThink couldn't be installed"),
    h("p", {}, message),
    h("div", { class: "actions" }, button("Try Again", "solid", install), button("Close", "soft", quit)),
  );
}

async function open() {
  try {
    await invoke("open_app");
  } catch (e) {
    failed(String(e));
  }
}

function quit() {
  if (!busy) invoke("quit");
}

async function start() {
  document.getElementById("minimise").addEventListener("click", () => invoke("minimize"));
  document.getElementById("close").addEventListener("click", quit);
  // The window moves when dragged anywhere but a button.
  addEventListener("mousedown", (e) => {
    if (e.button !== 0 || (e.target instanceof Element && e.target.closest("button"))) return;
    e.preventDefault();
    invoke("drag");
  });
  // Escape closes; Enter presses the step's main button (unless another button has the keyboard's focus).
  addEventListener("keydown", (e) => {
    if (e.key === "Escape") quit();
    if (e.key === "Enter" && !(document.activeElement instanceof HTMLButtonElement)) document.querySelector("#step .button.solid")?.click();
  });
  addEventListener("contextmenu", (e) => e.preventDefault());
  info = await invoke("info");
  await welcome();
  invoke("ready"); // shows the window, now that it's drawn
}

start();
