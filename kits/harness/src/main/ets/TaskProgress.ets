/** 纯数据接口。宿主负责会话隔离、修订号比较和持久化。 */
export interface ProgressItem {
  id: string;
  title: string;
  done: boolean;
}

export interface TodoBoard {
  version: number;
  items: ProgressItem[];
}

export interface TodoChange {
  board: TodoBoard;
  added: string[];
  removed: string[];
  retained: number;
}

/** 相同标题在同一清单内只出现一次。重排时保留标识和人工进度。 */
export function reviseTodos(current: TodoBoard, titles: string[], replace: boolean): TodoChange {
  const version = current.version + 1;
  if (!Number.isSafeInteger(version) || version < 1) throw new Error('Invalid version');
  const existing = new Map<string, ProgressItem>();
  for (const item of current.items) existing.set(item.title, item);
  const items: ProgressItem[] = [];
  const seen = new Set<string>();
  const added: string[] = [];
  if (!replace) {
    for (const item of current.items) {
      seen.add(item.title);
      items.push({ id: item.id, title: item.title, done: item.done });
    }
  }
  for (const raw of titles) {
    const title = raw.trim();
    if (!title || title.length > 120 || /[\r\n]/.test(title)) throw new Error('Invalid todo');
    if (seen.has(title)) continue;
    seen.add(title);
    const prior = existing.get(title);
    if (prior) items.push({ id: prior.id, title, done: prior.done });
    else {
      added.push(title);
      items.push({ id: version + '-' + added.length, title, done: false });
    }
  }
  const removed = current.items.filter((item: ProgressItem) => !seen.has(item.title)).map((item: ProgressItem) => item.title);
  const same = current.items.length === items.length && items.every((item: ProgressItem, i: number) => current.items[i].id === item.id);
  const board: TodoBoard = { version: same ? current.version : version, items };
  return { board, added, removed, retained: items.length - added.length };
}

export function progressItem(current: TodoBoard, id: string, done: boolean): TodoBoard {
  if (!current.items.some((item: ProgressItem) => item.id === id)) throw new Error('Unknown todo');
  const board = JSON.parse(JSON.stringify(current)) as TodoBoard;
  for (const item of board.items) {
    if (item.id === id && item.done !== done) {
      item.done = done;
      board.version++;
    }
  }
  return board;
}

export interface GoalCheck {
  status: string;
  quote: string;
  reason: string;
}

/** 仅核对证据齐全且逐字属于当前交付，最终验收由人决定。 */
export function goalReady(conditions: string[], evidence: GoalCheck[], delivery: string): boolean {
  return conditions.length > 0 && conditions.length === evidence.length &&
    conditions.every((value: string) => !!value.trim()) &&
    evidence.every((item: GoalCheck) => item.status === 'met' && !!item.reason.trim() &&
      !!item.quote.trim() && delivery.includes(item.quote));
}

/** 输入按拓扑顺序排列。只有变更节点、依赖其输出的节点和未完成节点需要重新执行。 */
export function affectedSteps(dependencies: number[][], changed: number, completed: boolean[]): number[] {
  if (!Number.isInteger(changed) || changed < 0 || changed >= dependencies.length ||
    completed.length !== dependencies.length) throw new Error('Invalid step');
  const affected = new Set<number>();
  dependencies.forEach((links: number[], index: number) => {
    if (links.some((ref: number) => !Number.isInteger(ref) || ref < 0 || ref >= index)) throw new Error('Invalid dependency');
    if (index === changed || !completed[index] || links.some((ref: number) => affected.has(ref))) affected.add(index);
  });
  return Array.from(affected);
}

/** 只合并处于同一授权范围、同一周期中的遗漏次数。 */
export function missedTriggers(due: number, interval: number, now: number): number {
  if (!Number.isSafeInteger(due) || !Number.isSafeInteger(now) ||
    !Number.isSafeInteger(interval) || interval <= 0) throw new Error('Invalid trigger');
  return now < due ? 0 : Math.floor((now - due) / interval) + 1;
}
