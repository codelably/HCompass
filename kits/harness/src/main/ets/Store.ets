import { Fact, SessionId, SessionStore } from './Contracts';

export function sessionKey(id: SessionId): string {
  const parts = [id.account, id.workspace, id.session];
  if (parts.some((p: string) => !p.trim() || p.length > 256)) throw new Error('Invalid session');
  return JSON.stringify(parts);
}

export function copyFact(event: Fact): Fact {
  return { occurredAt: event.occurredAt, schema: event.schema, seq: event.seq, turn: event.turn, kind: event.kind,
    text: event.text, operation: event.operation };
}

export class MemoryStore implements SessionStore {
  private rows: Map<string, Fact[]> = new Map();
  readAfter(key: string, seq: number): Fact[] {
    return (this.rows.get(key) ?? []).slice(seq).map(copyFact);
  }
  append(key: string, expected: number, event: Fact): void {
    const list = this.rows.get(key) ?? [];
    if (expected !== list.length || event.seq !== expected + 1) throw new Error('Sequence conflict');
    list.push(copyFact(event));
    this.rows.set(key, list);
  }
}
