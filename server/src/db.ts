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
