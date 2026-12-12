// The live map alone, for the Android parent app. The app shows this page and hands it what the server says: it
// asks POST /v1/family/live itself every 10 seconds, so this page never holds a sign-in and makes no calls of its
// own except for the map's pictures (OpenFreeMap). The app calls:
//   rethinkMap.set(answer, more)  the server's answer; more (the first time) as map.js's set(): { pin } or { focus }
//   rethinkMap.photo(id, url)     a child's picture, as a data: address, once the app has it
//   rethinkMap.focus(childId)     moves to a child
//   rethinkMap.me(lat, lon, accuracy, center)  where the parent is (the blue dot), from the phone; center: go there
// and the page asks the app to find the parent (the locate button, before it knows) by going to rethink-app://locate.
import { liveMap } from "./map.js";

const dark = new URLSearchParams(location.search).get("theme") === "dark";
document.documentElement.dataset.theme = dark ? "dark" : "light";

const photos = new Map(), waiting = new Map();
const view = liveMap(document.getElementById("map"), {
  dark,
  locate: () => { location.href = "rethink-app://locate"; },
  photo: (c) => photos.get(c.photo) ?? new Promise((ok) => {
    if (!waiting.has(c.photo)) waiting.set(c.photo, []);
    waiting.get(c.photo).push(ok);
  }),
});

const show = () => document.documentElement.classList.add("ready");
setTimeout(show, 4000); // in case the app's first answer is slow, the map still shows

window.rethinkMap = {
  set(answer, more) { view.set(answer, more || {}); show(); return true; },
  photo(id, url) {
    photos.set(id, url);
    for (const ok of waiting.get(id) ?? []) ok(url);
    waiting.delete(id);
  },
  focus: (id) => view.focus(id),
  me(lat, lon, accuracy, center) { view.me({ lat, lon, accuracy }); if (center) view.centerOnMe(); return true; },
  centerOnMe: () => view.centerOnMe(),
};
addEventListener("resize", () => view.resize());
