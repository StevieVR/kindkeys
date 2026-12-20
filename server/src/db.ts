// The database the server uses: Cloudflare D1 in production, SQLite (node:sqlite) on a test machine.
export type Param = string | number | null;
export type Row = Record<string, any>;

export interface Db {
  all(sql: string, ...params: Param[]): Promise<Row[]>;
  first(sql: string, ...params: Param[]): Promise<Row | null>;
  run(sql: string, ...params: Param[]): Promise<{ changes: number; lastId: number }>;
}

// Cloudflare D1 (only the parts used here).
interface D1Statement {
  bind(...values: unknown[]): D1Statement;
  all(): Promise<{ results: Row[] }>;
  first(): Promise<Row | null>;
  run(): Promise<{ meta: { changes: number; last_row_id: number } }>;
}
export interface D1Database { prepare(sql: string): D1Statement }

export function d1Db(d1: D1Database): Db {
  return {
    async all(sql, ...p) { return (await d1.prepare(sql).bind(...p).all()).results },
    async first(sql, ...p) { return await d1.prepare(sql).bind(...p).first() },
    async run(sql, ...p) {
      const r = await d1.prepare(sql).bind(...p).run();
      return { changes: r.meta.changes, lastId: r.meta.last_row_id };
    },
  };
}

// node:sqlite's DatabaseSync (only the parts used here), so this file doesn't import Node modules.
interface SyncStatement {
  all(...p: Param[]): unknown[];
  get(...p: Param[]): unknown;
  run(...p: Param[]): { changes: number | bigint; lastInsertRowid: number | bigint };
}
export interface SyncDatabase { prepare(sql: string): SyncStatement }

export const MIGRATIONS = ["0001_initial.sql", "0002_alert_kinds.sql", "0003_unlink_codes.sql", "0004_profile_photos.sql", "0005_birth_dates.sql", "0006_reset_codes.sql", "0007_push_live.sql", "0008_parent_push.sql", "0009_signup_codes.sql", "0010_alert_review_app_icons.sql", "0011_email_activity.sql", "0012_terms_unsubscribe.sql", "0013_google_signin.sql", "0014_family_lookups.sql", "0015_bonus_until.sql", "0016_passcode_sync.sql", "0017_child_device_lookups.sql"];

/** Brings a test database up to date: each statement once (D1 keeps its own list of what it ran). */
export function migrate(db: SyncDatabase & { exec(sql: string): void }, read: (name: string) => string): void {
  for (const name of MIGRATIONS) {
    for (const sql of read(name).replace(/--.*$/gm, "").split(";").map((s) => s.trim()).filter(Boolean)) {
      try { db.exec(sql) } catch (e) { if (!/duplicate column/i.test(String(e))) throw e }
    }
  }
}

export function syncDb(db: SyncDatabase): Db {
  return {
    async all(sql, ...p) { return db.prepare(sql).all(...p) as Row[] },
    async first(sql, ...p) { return (db.prepare(sql).get(...p) as Row | undefined) ?? null },
    async run(sql, ...p) {
      const r = db.prepare(sql).run(...p);
      return { changes: Number(r.changes), lastId: Number(r.lastInsertRowid) };
    },
  };
}
