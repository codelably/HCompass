import { diagnoseDocument } from './Project';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { DocumentStore } from './SessionTools';

export interface ScheduledTask {
  interval?: number;
  missed?: number;
  lastDecision?: string;
  id: string;
  scope: string;
  title: string;
  route: string;
  model: string;
  prompt: string;
  due: number;
  status: string;
  started: number;
  attempts: number;
  result: string;
  tokens: number;
  reminder: number;
  revision: string;
}

function revision(): string {
  return util.generateRandomUUID();
}

export function inspectCopies(docs: DocumentStore, scope: string): string {
  const names = docs.names(scope);
  const matches: string[] = [];
  const issues: string[] = [];
  let lines = 0;
  for (const name of names) {
    const body = docs.read(scope, name);
    if (issues.length < 6) issues.push(...diagnoseDocument(name, body).slice(0, 6 - issues.length));
    const rows = body.split(/\r?\n/);
    for (let i = 0; i < rows.length; i++) {
      if (/\b(TODO|FIXME)\b|待复核|待处理/i.test(rows[i])) {
        lines++;
        if (matches.length < 6) matches.push(name + ' · 第 ' + (i + 1) + ' 行');
      }
    }
  }
  return '已检查 ' + names.length + ' 个文件，发现 ' + lines + ' 行待处理标记。' +
    (lines ? '\n' + matches.join('\n') + (lines > 6 ? '\n仅显示前 6 行' : '') : '') +
    (issues.length ? '\n格式与冲突检查（最多 6 处）\n' + issues.join('\n') : '');
}

/** 以工作区展示，以会话归属。原子更新版本号，防止其他窗口或过期回调覆盖新结果。 */
export class ScheduleStore {
  private db: relationalStore.RdbStore;
  private owner: string;

  constructor(db: relationalStore.RdbStore, owner: string) {
    this.db = db;
    this.owner = owner;
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_schedule (id TEXT PRIMARY KEY, owner TEXT NOT NULL,' +
      ' scope TEXT NOT NULL, due INTEGER NOT NULL, revision TEXT NOT NULL, payload TEXT NOT NULL)');
  }

  list(): ScheduledTask[] {
    const rows = this.db.querySqlSync('SELECT payload FROM hh_schedule WHERE owner=? ORDER BY due, rowid', [this.owner]);
    const tasks: ScheduledTask[] = [];
    try {
      while (rows.goToNextRow()) tasks.push(JSON.parse(rows.getString(0)) as ScheduledTask);
      return tasks;
    } finally { rows.close(); }
  }

  add(scope: string, title: string, route: string, model: string, prompt: string, due: number, interval: number = 0): ScheduledTask {
    const item: ScheduledTask = { id: revision(), scope, title, route, model, prompt, due, interval, status: 'queued',
      started: 0, result: '', attempts: 0, tokens: 0, reminder: -1, revision: revision() };
    this.db.executeSync('INSERT INTO hh_schedule VALUES(?,CASE WHEN (SELECT COUNT(*) FROM hh_schedule WHERE owner=?) < 30 ' +
      'THEN ? END,?,?,?,?)', [item.id, this.owner, this.owner, scope, due, item.revision, JSON.stringify(item)]);
    return item;
  }

  change(previous: ScheduledTask, update: (next: ScheduledTask) => void): ScheduledTask | undefined {
    const next = JSON.parse(JSON.stringify(previous)) as ScheduledTask;
    update(next);
    next.revision = revision();
    this.db.executeSync('UPDATE hh_schedule SET due=?,revision=?,payload=? WHERE id=? AND owner=? AND scope=? AND revision=? AND payload=?',
      [next.due, next.revision, JSON.stringify(next), previous.id, this.owner, previous.scope, previous.revision, JSON.stringify(previous)]);
    const rows = this.db.querySqlSync('SELECT revision FROM hh_schedule WHERE owner=? AND id=?', [this.owner, next.id]);
    try { return rows.goToNextRow() && rows.getString(0) === next.revision ? next : undefined; }
    finally { rows.close(); }
  }

  remove(task: ScheduledTask): void {
    this.db.executeSync('DELETE FROM hh_schedule WHERE id=? AND owner=? AND revision=?', [task.id, this.owner, task.revision]);
  }
}
