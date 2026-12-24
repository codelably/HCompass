import { relationalStore } from '@kit.ArkData';
import { TodoRepository } from './MeetingExample';

// 每个业务账户使用独立数据库。单行保存一批待办，唯一键保证重试不重复创建。
export class RdbTodoRepository implements TodoRepository {
  private db: relationalStore.RdbStore;
  constructor(db: relationalStore.RdbStore) {
    this.db = db;
    try {
      db.executeSync('CREATE TABLE IF NOT EXISTS meeting_todos (operation TEXT PRIMARY KEY, items TEXT NOT NULL)');
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
  }

  async saveOnce(operation: string, items: string[]): Promise<void> {
    const payload = JSON.stringify(items);
    try {
      this.db.executeSync('INSERT OR IGNORE INTO meeting_todos(operation, items) VALUES(?, ?)', [operation, payload]);
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
    if (JSON.stringify(this.find(operation)) !== payload) throw new Error('Operation content conflict');
  }

  find(operation: string): string[] | undefined {
    try {
      const rows = this.db.querySqlSync('SELECT items FROM meeting_todos WHERE operation=?', [operation]);
      try {
        if (rows.goToNextRow()) return JSON.parse(rows.getString(0)) as string[];
        return undefined;
      } finally {
        rows.close();
      }
    } catch (error) {
      throw new Error('Database operation failed: ' + (error as Error).name);
    }
  }
}
