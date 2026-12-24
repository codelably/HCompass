import type { StationProject } from './ProjectStation';
import { textDigest } from './SessionTools';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { Fact, StoredValue, VersionStorage, upgradeValue, ProjectManifest, readProjectManifest,
  visibleMessage, SessionMatch, messageExcerpt } from '@codelably/harness';

export interface SpaceEntry {
  id: string;
  name: string;
  root: string;
  station: string;
}

export class SpaceDirectory {
  private storage: VersionStorage;
  private record: StoredValue;
  constructor(storage: VersionStorage) {
    this.storage = storage;
    this.record = upgradeValue(storage, 'config', 'projects', 1, () => '[]');
  }

  list(): SpaceEntry[] {
    return JSON.parse(this.record.body) as SpaceEntry[];
  }

  get(id: string): SpaceEntry {
    const item = this.list().find((row: SpaceEntry) => row.id === id);
    if (!item || !/^project-[a-f0-9-]{36}$/i.test(id)) throw new Error('Unknown project');
    return item;
  }

  current(id: string): SpaceEntry {
    const latest = new SpaceDirectory(this.storage);
    const value = latest.get(id);
    if (JSON.stringify(this.get(id)) !== JSON.stringify(value)) throw new Error('Project changed');
    return value;
  }

  save(id: string, name: string, root: string, station: string): SpaceEntry {
    const input: ProjectManifest = { schema: 1, name, root };
    const manifest = readProjectManifest(JSON.stringify(input));
    const rows = this.list();
    if (id) this.get(id);
    if ((!id && rows.length >= 32) || rows.some((item: SpaceEntry) =>
      item.id !== id && item.name.toLowerCase() === manifest.name.toLowerCase())) throw new Error('Duplicate project');
    const next: SpaceEntry = { id: id || 'project-' + util.generateRandomUUID(), name: manifest.name, root, station };
    const record = this.record;
    this.storage.commit([{ category: record.category, key: record.key, schema: record.schema,
      revision: record.revision, body: JSON.stringify([next].concat(rows.filter((row: SpaceEntry) => row.id !== id))) }]);
    this.record = this.storage.get('config', 'projects') as StoredValue;
    return next;
  }
}

export interface SessionEdge {
  session: string;
  title: string;
  parent: boolean;
  seq: number;
}

/** 只为已登记会话的用户问题和最终回答建立检索投影。水位与投影同事务递增。 */
export class DialogueIndex {
  private db: relationalStore.RdbStore;
  private owner: string;
  constructor(db: relationalStore.RdbStore, owner: string) {
    this.db = db;
    this.owner = owner;
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_messages (scope TEXT NOT NULL, seq INTEGER NOT NULL, ' +
      'turn TEXT NOT NULL, role TEXT NOT NULL, body TEXT NOT NULL, folded TEXT NOT NULL, PRIMARY KEY(scope,seq))');
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_index_tail (scope TEXT PRIMARY KEY, seq INTEGER NOT NULL)');
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_children (scope TEXT PRIMARY KEY, parent TEXT NOT NULL, seq INTEGER NOT NULL)');
  }

  private advance(): boolean {
    const db = this.db;
    db.beginTransaction();
    try {
      const rows = db.querySqlSync('SELECT c.scope,e.payload,e.seq FROM hh_chats c LEFT JOIN hh_index_tail t ON t.scope=c.scope ' +
        'JOIN harness_events e ON e.scope=c.scope AND e.seq>coalesce(t.seq,0) WHERE c.owner=? ORDER BY c.scope,e.seq LIMIT 128',
        [this.owner]);
      const tail = new Map<string, number>();
      let count = 0;
      try {
        while (rows.goToNextRow()) {
          const scope = rows.getString(0);
          const fact = JSON.parse(rows.getString(1)) as Fact;
          if (fact.seq !== Number(rows.getString(2))) throw new Error('Invalid journal');
          const msg = visibleMessage('', '', fact);
          if (msg) db.executeSync('INSERT OR REPLACE INTO hh_messages VALUES(?,?,?,?,?,?)',
            [scope, msg.seq, msg.turn, msg.role, msg.text, msg.text.toLowerCase()]);
          tail.set(scope, fact.seq);
          count++;
        }
      } finally { rows.close(); }
      tail.forEach((seq: number, scope: string) => db.executeSync('INSERT OR REPLACE INTO hh_index_tail VALUES(?,?)', [scope, seq]));
      db.commit();
      return count === 128;
    } catch (err) { db.rollBack(); throw new Error('Cannot index conversation'); }
  }

  titles(query: string): string[] {
    while (this.advance()) {}
    const needle = query.toLowerCase();
    const rows = this.db.querySqlSync('SELECT c.id FROM hh_chats c WHERE c.owner=? AND (instr(lower(c.title),?)>0 ' +
      'OR EXISTS (SELECT 1 FROM hh_messages m WHERE m.scope=c.scope AND instr(m.folded,?)>0)) ORDER BY c.changed DESC LIMIT 100',
      [this.owner, needle, needle]);
    const matches: string[] = [];
    try { while (rows.goToNextRow()) matches.push(rows.getString(0)); } finally { rows.close(); }
    return matches;
  }

  search(query: string, session: string = '', offset: number = 0): SessionMatch[] {
    const needle = query.trim().toLowerCase();
    if ((!needle && !session) || needle.length > 120 || !Number.isSafeInteger(offset) || offset < 0) return [];
    while (this.advance()) { /* 旧会话按批次恢复，提交后才向前推进。 */ }
    const rows = this.db.querySqlSync('SELECT c.id,c.title,m.seq,m.turn,m.role,m.body FROM hh_chats c ' +
      'JOIN hh_messages m ON m.scope=c.scope WHERE c.owner=? AND (?=\'\' OR c.id=?) AND instr(m.folded,?)>0 ' +
      'ORDER BY c.changed DESC,c.id DESC,m.seq DESC LIMIT 30 OFFSET ?', [this.owner, session, session, needle, offset]);
    const result: SessionMatch[] = [];
    try {
      while (rows.goToNextRow()) result.push({ session: rows.getString(0), title: rows.getString(1),
        seq: Number(rows.getString(2)), turn: rows.getString(3), role: rows.getString(4),
        text: messageExcerpt(rows.getString(5), needle) });
    } finally { rows.close(); }
    return result;
  }

  link(parent: string, seq: number, scope: string, session: string, title: string): void {
    const db = this.db;
    db.beginTransaction();
    try {
      const event = db.querySqlSync('SELECT e.payload FROM harness_events e JOIN hh_chats c ON c.scope=e.scope ' +
        'WHERE c.owner=? AND c.scope=? AND e.seq=?', [this.owner, parent, seq]);
      try {
        if (!event.goToNextRow() || !visibleMessage('', '', JSON.parse(event.getString(0)) as Fact)) throw new Error('Missing parent');
      } finally { event.close(); }
      db.executeSync('INSERT INTO hh_chats VALUES(?,?,?,?,?)', [scope, this.owner, session, title, Date.now()]);
      db.executeSync('INSERT INTO hh_children VALUES(?,?,?)', [scope, parent, seq]);
      db.commit();
    } catch (err) { db.rollBack(); throw new Error('Cannot create child'); }
  }

  relations(scope: string): SessionEdge[] {
    const rows = this.db.querySqlSync('SELECT c.id,c.title,c.scope,h.parent,h.seq FROM hh_children h JOIN hh_chats c ' +
      'ON (h.parent=? AND c.scope=h.scope OR h.scope=? AND c.scope=h.parent) WHERE c.owner=?', [scope, scope, this.owner]);
    const list: SessionEdge[] = [];
    try {
      while (rows.goToNextRow()) list.push({ session: rows.getString(0), title: rows.getString(1),
        parent: rows.getString(2) === rows.getString(3), seq: Number(rows.getString(4)) });
    } finally { rows.close(); }
    return list;
  }
}


export function stationBinding(project: StationProject): string {
  return textDigest(JSON.stringify([project.id, project.url, project.caData ?? '']));
}
