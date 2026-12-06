// A child's rules, set by a parent and followed by the child's phones. Everything a phone can't do
// (an iPhone can't limit apps without Apple's paid Family Controls permission) it reports instead.

export type Schedule = { enabled: boolean; start: string; end: string; days: number[] }; // days: 0 = Sunday

export type Policy = {
  keyboard: {
    alerts: boolean;        // tell the parent when a hurtful message is sent anyway
    shareText: boolean;     // include the message itself (off: only that one was sent, and where)
    wellbeing: boolean;     // tell the parent when a message suggests the child is struggling
  };
  screenTime: {
    enabled: boolean;
    dailyMinutes: (number | null)[]; // Sunday..Saturday; null = no limit that day
    downtime: Schedule;              // bedtime: only always-allowed apps
    schoolTime: Schedule;            // school hours: only always-allowed apps
  };
  apps: {
    limits: Record<string, number>; // package -> minutes a day
    blocked: string[];
    alwaysAllowed: string[];        // still work during downtime and after the daily limit
    approveNew: boolean;            // newly installed apps wait for a parent's OK
  };
  web: {
    safeSearch: boolean;
    blockAdult: boolean;
    allowListOnly: boolean;         // only sites in "allowed"
    allowed: string[];
    blocked: string[];
  };
  location: { enabled: boolean };
};

export function defaultPolicy(): Policy {
  return {
    keyboard: { alerts: true, shareText: true, wellbeing: true },
    screenTime: {
      enabled: false,
      dailyMinutes: [null, null, null, null, null, null, null],
      downtime: { enabled: false, start: "21:00", end: "07:00", days: [0, 1, 2, 3, 4, 5, 6] },
      schoolTime: { enabled: false, start: "08:30", end: "15:00", days: [1, 2, 3, 4, 5] },
    },
    apps: { limits: {}, blocked: [], alwaysAllowed: [], approveNew: false },
    web: { safeSearch: true, blockAdult: true, allowListOnly: false, allowed: [], blocked: [] },
    location: { enabled: false },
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

/** The rules from a parent's change, checked, on top of the current rules (unknown fields are dropped). */
export function mergePolicy(input: unknown, base: Policy): Policy {
  const i = isObj(input) ? input : {};
  const k = isObj(i.keyboard) ? i.keyboard : {};
  const st = isObj(i.screenTime) ? i.screenTime : {};
  const a = isObj(i.apps) ? i.apps : {};
  const w = isObj(i.web) ? i.web : {};
  const l = isObj(i.location) ? i.location : {};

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

  return {
    keyboard: {
      alerts: bool(k.alerts, base.keyboard.alerts),
      shareText: bool(k.shareText, base.keyboard.shareText),
      wellbeing: bool(k.wellbeing, base.keyboard.wellbeing),
    },
    screenTime: {
      enabled: bool(st.enabled, base.screenTime.enabled),
      dailyMinutes: daily,
      downtime: schedule(st.downtime, base.screenTime.downtime),
      schoolTime: schedule(st.schoolTime, base.screenTime.schoolTime),
    },
    apps: {
      limits,
      blocked: list(a.blocked, base.apps.blocked, PACKAGE),
      alwaysAllowed: list(a.alwaysAllowed, base.apps.alwaysAllowed, PACKAGE),
      approveNew: bool(a.approveNew, base.apps.approveNew),
    },
    web: {
      safeSearch: bool(w.safeSearch, base.web.safeSearch),
      blockAdult: bool(w.blockAdult, base.web.blockAdult),
      allowListOnly: bool(w.allowListOnly, base.web.allowListOnly),
      allowed: list(w.allowed, base.web.allowed, HOST, true),
      blocked: list(w.blocked, base.web.blocked, HOST, true),
    },
    location: { enabled: bool(l.enabled, base.location.enabled) },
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
