// A child's rules, set by a parent and followed by the child's phones. Everything a phone can't do
// (an iPhone can't limit apps without Apple's paid Family Controls permission) it reports instead.

export type Schedule = { enabled: boolean; start: string; end: string; days: number[] }; // days: 0 = Sunday

export type Policy = {
  keyboard: {
    warn: boolean;          // ask the child "Are you sure?" before a hurtful message is sent
    alerts: boolean;        // tell the parent when a hurtful message is sent anyway
    shareText: boolean;     // include the message itself (off: only that one was sent, and where)
    wellbeing: boolean;     // tell the parent when a message suggests the child is struggling
    incoming: boolean;      // Android: also check messages the child receives (from notifications)
    photos: boolean;        // check new pictures on the child's phone for nudity, on the phone; the parent only gets an alert
  };
  screenTime: {
    enabled: boolean;
    dailyMinutes: (number | null)[]; // Sunday..Saturday; null = no limit that day
    downtime: Schedule;              // bedtime: only always-allowed apps
    schoolTime: Schedule;            // moved into routines (as School): always off, kept for older phones
    routines: Routine[];             // the parent's own times, like homework: blocks app types, or everything
  };
  apps: {
    limits: Record<string, number>; // package -> minutes a day
    blocked: string[];
    alwaysAllowed: string[];        // still work during downtime and after the daily limit
    approveNew: boolean;            // newly installed apps wait for a parent's OK
    categoryLimits: Record<string, number>; // category (CATEGORIES) -> minutes a day for all its apps together
  };
  web: {
    safeSearch: boolean;
    blockAdult: boolean;
    allowListOnly: boolean;         // only sites in "allowed"
    allowed: string[];
    blocked: string[];
    searchAlerts: boolean;          // Android: tell the parent about worrying searches
    history: boolean;               // Android: keep the websites, YouTube videos and searches for the parent to see
  };
  location: {
    enabled: boolean;
    places: Place[];                // the parent is told when the child arrives or leaves
    placeAlerts: boolean;
  };
  phone: {
    sos: boolean;                   // an SOS button on the child's phone
    requests: boolean;              // the child can ask for more time, an app or a website
    uninstallProtection: boolean;   // Android: ReThink can't be removed without the parent being told
  };
};

/**
 * A routine: a time of the parent's own (homework, dinner, family time) on some days, when chosen kinds of apps
 * (CATEGORIES) are blocked, or every app but the always-allowed ones if none are chosen.
 */
export type Routine = Schedule & { id: string; name: string; icon: string; block: string[] };

export type Place = { id: string; name: string; lat: number; lon: number; radius: number }; // radius in metres

/** App categories a limit can be set for, as Android names them. */
export const CATEGORIES = ["game", "social", "video", "audio", "image", "news"];

/**
 * School Time is one of the routines now, called School (blocking everything but Always Allowed, as it did). Its
 * old setting stays in the policy, off and with no days, for phones running an older ReThink.
 */
const SCHOOL_TIME_MOVED: Schedule = { enabled: false, start: "08:30", end: "15:00", days: [] };
const schoolRoutine = (s: Schedule): Routine => ({ id: "school", name: "School", icon: "book", block: [], enabled: s.enabled, start: s.start, end: s.end, days: s.days });

export function defaultPolicy(): Policy {
  return {
    keyboard: { warn: true, alerts: true, shareText: true, wellbeing: true, incoming: true, photos: true },
    screenTime: {
      enabled: false,
      dailyMinutes: [null, null, null, null, null, null, null],
      downtime: { enabled: false, start: "21:00", end: "07:00", days: [0, 1, 2, 3, 4, 5, 6] },
      schoolTime: { ...SCHOOL_TIME_MOVED },
      routines: [schoolRoutine({ enabled: false, start: "08:30", end: "15:00", days: [1, 2, 3, 4, 5] })],
    },
    apps: { limits: {}, blocked: [], alwaysAllowed: [], approveNew: false, categoryLimits: {} },
    web: { safeSearch: true, blockAdult: true, allowListOnly: false, allowed: [], blocked: [], searchAlerts: true, history: true },
    location: { enabled: true, places: [], placeAlerts: true },
    phone: { sos: true, requests: true, uninstallProtection: true },
  };
}

const PACKAGE = /^[A-Za-z0-9_.\-]{1,200}$/;
const HOST = /^[a-z0-9.\-]{1,253}$/;
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const bool = (v: unknown, d: boolean) => (typeof v === "boolean" ? v : d);
const minutes = (v: unknown) => (typeof v === "number" && isFinite(v) ? Math.max(0, Math.min(1440, Math.round(v))) : null);

function list(v: unknown, d: string[], ok: RegExp, lower = false): string[] {
  if (!Array.isArray(v)) return d;
  const out = new Set<string>();
  for (const x of v) {
    if (typeof x !== "string") continue;
    const s = lower ? x.trim().toLowerCase().replace(/^https?:\/\//, "").replace(/\/.*$/, "") : x.trim();
    if (ok.test(s)) out.add(s);
    if (out.size >= 500) break;
  }
  return [...out];
}

function schedule(v: unknown, d: Schedule): Schedule {
  if (!isObj(v)) return d;
  const days = Array.isArray(v.days)
    ? [...new Set(v.days.filter((x): x is number => Number.isInteger(x) && x >= 0 && x <= 6))].sort()
    : d.days;
  return {
    enabled: bool(v.enabled, d.enabled),
    start: typeof v.start === "string" && TIME.test(v.start) ? v.start : d.start,
    end: typeof v.end === "string" && TIME.test(v.end) ? v.end : d.end,
    days,
  };
}

/** The symbols a routine can show (SF Symbols names; the website and Android draw their own of each). */
export const ROUTINE_ICONS = ["book", "fork.knife", "moon", "figure.run", "house", "car", "music.note", "star"];

function routines(v: unknown, d: Routine[]): Routine[] {
  if (!Array.isArray(v)) return d;
  const out: Routine[] = [];
  for (const x of v.slice(0, 10)) {
    if (!isObj(x)) continue;
    const name = typeof x.name === "string" ? x.name.trim().slice(0, 40) : "";
    if (!name) continue;
    const id = typeof x.id === "string" && /^[A-Za-z0-9_-]{1,40}$/.test(x.id) ? x.id : `routine${out.length + 1}`;
    const icon = typeof x.icon === "string" && ROUTINE_ICONS.includes(x.icon) ? x.icon : "star";
    const block = Array.isArray(x.block) ? [...new Set(x.block.filter((c): c is string => typeof c === "string" && CATEGORIES.includes(c)))] : [];
    out.push({ id, name, icon, block, ...schedule(x, { enabled: true, start: "16:00", end: "18:00", days: [1, 2, 3, 4, 5] }) });
  }
  return out;
}

function places(v: unknown, d: Place[]): Place[] {
  if (!Array.isArray(v)) return d;
  const out: Place[] = [];
  for (const x of v.slice(0, 20)) {
    if (!isObj(x)) continue;
    const name = typeof x.name === "string" ? x.name.trim().slice(0, 40) : "";
    const lat = x.lat, lon = x.lon;
    if (!name || typeof lat !== "number" || typeof lon !== "number" || !isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) continue;
    const id = typeof x.id === "string" && /^[A-Za-z0-9_-]{1,40}$/.test(x.id) ? x.id : `place${out.length + 1}`;
    const r = typeof x.radius === "number" && isFinite(x.radius) ? Math.round(x.radius) : 150;
    out.push({ id, name, lat: Math.round(lat * 1e6) / 1e6, lon: Math.round(lon * 1e6) / 1e6, radius: Math.max(50, Math.min(2000, r)) });
  }
  return out;
}

/** The rules from a parent's change, checked, on top of the current rules (unknown fields are dropped). */
export function mergePolicy(input: unknown, base: Policy): Policy {
  const i = isObj(input) ? input : {};
  const k = isObj(i.keyboard) ? i.keyboard : {};
  const st = isObj(i.screenTime) ? i.screenTime : {};
  const a = isObj(i.apps) ? i.apps : {};
  const w = isObj(i.web) ? i.web : {};
  const l = isObj(i.location) ? i.location : {};
  const ph = isObj(i.phone) ? i.phone : {};

  let daily = base.screenTime.dailyMinutes;
  if (Array.isArray(st.dailyMinutes) && st.dailyMinutes.length === 7) daily = st.dailyMinutes.map(minutes);

  let limits = base.apps.limits;
  if (isObj(a.limits)) {
    limits = {};
    for (const [pkg, m] of Object.entries(a.limits).slice(0, 500)) {
      const mm = minutes(m);
      if (PACKAGE.test(pkg) && mm !== null) limits[pkg] = mm;
    }
  }

  let categoryLimits = base.apps.categoryLimits;
  if (isObj(a.categoryLimits)) {
    categoryLimits = {};
    for (const [cat, m] of Object.entries(a.categoryLimits)) {
      const mm = minutes(m);
      if (CATEGORIES.includes(cat) && mm !== null) categoryLimits[cat] = mm;
    }
  }

  // A School Time from before (its days not yet cleared) becomes the School routine, on or off as it was, once.
  let schoolTime = schedule(st.schoolTime, base.screenTime.schoolTime);
  let routineList = routines(st.routines, base.screenTime.routines);
  if (schoolTime.days.length) {
    if (!routineList.some((r) => r.id === "school")) routineList = [schoolRoutine(schoolTime), ...routineList].slice(0, 10);
    schoolTime = { ...SCHOOL_TIME_MOVED };
  }

  return {
    keyboard: {
      warn: bool(k.warn, base.keyboard.warn),
      alerts: bool(k.alerts, base.keyboard.alerts),
      shareText: bool(k.shareText, base.keyboard.shareText),
      wellbeing: bool(k.wellbeing, base.keyboard.wellbeing),
      incoming: bool(k.incoming, base.keyboard.incoming),
      photos: bool(k.photos, base.keyboard.photos),
    },
    screenTime: {
      enabled: bool(st.enabled, base.screenTime.enabled),
      dailyMinutes: daily,
      downtime: schedule(st.downtime, base.screenTime.downtime),
      schoolTime,
      routines: routineList,
    },
    apps: {
      limits,
      blocked: list(a.blocked, base.apps.blocked, PACKAGE),
      alwaysAllowed: list(a.alwaysAllowed, base.apps.alwaysAllowed, PACKAGE),
      approveNew: bool(a.approveNew, base.apps.approveNew),
      categoryLimits,
    },
    web: {
      safeSearch: bool(w.safeSearch, base.web.safeSearch),
      blockAdult: bool(w.blockAdult, base.web.blockAdult),
      allowListOnly: bool(w.allowListOnly, base.web.allowListOnly),
      allowed: list(w.allowed, base.web.allowed, HOST, true),
      blocked: list(w.blocked, base.web.blocked, HOST, true),
      searchAlerts: bool(w.searchAlerts, base.web.searchAlerts),
      history: bool(w.history, base.web.history),
    },
    location: {
      enabled: bool(l.enabled, base.location.enabled),
      places: places(l.places, base.location.places),
      placeAlerts: bool(l.placeAlerts, base.location.placeAlerts),
    },
    phone: {
      sos: bool(ph.sos, base.phone.sos),
      requests: bool(ph.requests, base.phone.requests),
      uninstallProtection: bool(ph.uninstallProtection, base.phone.uninstallProtection),
    },
  };
}

/** A stored policy, filled in with defaults for anything added since it was saved. */
export function readPolicy(json: string | null): Policy {
  try {
    return mergePolicy(JSON.parse(json ?? "{}"), defaultPolicy());
  } catch {
    return defaultPolicy();
  }
}
