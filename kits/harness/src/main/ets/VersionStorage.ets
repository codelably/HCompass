import { relationalStore } from '@kit.ArkData';

/** 按工作区和类别隔离的宿主数据。revision 用于并发控制，schema 用于数据升级。 */
export interface StoredValue {
  category: string;
  key: string;
  schema: number;
  revision: number;
  body: string;
}

export interface VersionStorage {
  get(category: string, key: string): StoredValue | undefined;
  commit(changes: StoredValue[]): void;
  subscribe(listener: (value: StoredValue) => void): () => void;
}

export class RdbVersionStorage implements VersionStorage {
  private db: relationalStore.RdbStore;
  private scope: string;
  private listeners: Set<(value: StoredValue) => void> = new Set<(value: StoredValue) => void>();

  constructor(db: relationalStore.RdbStore, scope: string) {
    if (!scope.trim()) throw new Error('Missing namespace');
    this.db = db;
    this.scope = scope;
    db.executeSync('CREATE TABLE IF NOT EXISTS harness_values (scope TEXT NOT NULL, category TEXT NOT NULL, ' +
      'name TEXT NOT NULL, schema_no INTEGER NOT NULL, revision INTEGER NOT NULL, body TEXT NOT NULL,' +
      ' PRIMARY KEY(scope,category,name))');
  }

  get(category: string, key: string): StoredValue | undefined {
    const rows = this.db.querySqlSync('SELECT cast(schema_no as text),cast(revision as text),body FROM harness_values WHERE scope=? AND category=? AND name=?',
      [this.scope, category, key]);
    try {
      if (!rows.goToNextRow()) return undefined;
      return { category, key, schema: Number(rows.getString(0)), revision: Number(rows.getString(1)), body: rows.getString(2) };
    } finally { rows.close(); }
  }

  subscribe(listener: (value: StoredValue) => void): () => void {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  }

  /** 输入 revision 是调用方最后读到的版本，新记录传 0。整批成功后才通知。 */
  commit(changes: StoredValue[]): void {
    if (!changes.length) return;
    const next: StoredValue[] = [];
    const seen = new Set<string>();
    this.db.beginTransaction();
    try {
      for (const item of changes) {
        const name = JSON.stringify([item.category, item.key]);
        const old = this.get(item.category, item.key);
        if (seen.has(name) || !item.category.trim() || !item.key.trim() || typeof item.body !== 'string' ||
          !Number.isSafeInteger(item.schema) || item.schema < (old?.schema ?? 1) ||
          item.revision !== (old?.revision ?? 0)) throw new Error('Stale record');
        seen.add(name);
        const revision = item.revision + 1;
        this.db.executeSync('INSERT OR REPLACE INTO harness_values VALUES(?,?,?,?,?,?)',
          [this.scope, item.category, item.key, item.schema, revision, item.body]);
        next.push({ category: item.category, key: item.key, schema: item.schema, revision, body: item.body });
      }
      this.db.commit();
    } catch (e) {
      this.db.rollBack();
      throw new Error('Storage conflict');
    }
    for (const row of next) {
      this.listeners.forEach((notify: (value: StoredValue) => void) => {
        try { notify({ category: row.category, key: row.key, schema: row.schema, revision: row.revision, body: row.body }); }
        catch (err) { /* 已提交，订阅者异常不改变写入结果。 */ }
      });
    }
  }
}

/** 每一版独立提交。重开时从最后一次成功的版本继续。 */
export function upgradeValue(store: VersionStorage, category: string, key: string, schema: number,
  convert: (previous: string, target: number) => string): StoredValue {
  let row = store.get(category, key);
  if (!Number.isSafeInteger(schema) || schema < 1 || (row && row.schema > schema)) throw new Error('Unknown schema');
  while (!row || row.schema < schema) {
    const target = (row?.schema ?? 0) + 1;
    const body = convert(row?.body ?? '', target);
    store.commit([{ category, key, schema: target, revision: row?.revision ?? 0, body }]);
    row = store.get(category, key);
    if (!row || row.schema < target || row.schema > schema) throw new Error('Migration failed');
  }
  return row;
}
