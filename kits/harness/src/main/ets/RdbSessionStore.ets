import { relationalStore } from '@kit.ArkData';
import { Fact, SessionStore } from './Contracts';

/** 由宿主打开、隔离和关闭数据库。单条条件插入同时检查尾序号并落盘。 */
export class RdbSessionStore implements SessionStore {
  private db: relationalStore.RdbStore;
  constructor(db: relationalStore.RdbStore) {
    this.db = db;
    try {
      this.db.executeSync('CREATE TABLE IF NOT EXISTS harness_events (' +
        'scope TEXT NOT NULL, seq INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope, seq))');
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
  }

  append(key: string, expected: number, event: Fact): void {
    if (event.seq !== expected + 1) throw new Error('Invalid sequence');
    // 通过唯一约束拒绝并发写，序号不连续时由 NOT NULL 约束拒绝。
    try {
      this.db.executeSync('INSERT INTO harness_events(scope,seq,payload) VALUES(?, ' +
        'CASE WHEN (SELECT COALESCE(MAX(seq),0) FROM harness_events WHERE scope=?)=? THEN ? END, ?)',
        [key, key, expected, event.seq, JSON.stringify(event)]);
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
  }

  readAfter(key: string, seq: number): Fact[] {
    try {
      const rows = this.db.querySqlSync('SELECT payload FROM harness_events WHERE scope=? AND seq>? ORDER BY seq',
        [key, seq]);
      const list: Fact[] = [];
      try {
        while (rows.goToNextRow()) {
          const fact = JSON.parse(rows.getString(0)) as Fact;
          if (fact.schema !== 1 || fact.seq !== seq + list.length + 1) throw new Error('Invalid journal');
          list.push(fact);
        }
      } finally {
        rows.close();
      }
      return list;
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
  }
}
