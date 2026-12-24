export interface ComposerTrigger {
  kind: string;
  start: number;
  end: number;
  query: string;
}

// ArkUI 选择区和 String.slice 都按 UTF-16 偏移计数。选区、邮箱和路径不作为快捷操作。
export function composerTrigger(draft: string, caret: number): ComposerTrigger | undefined {
  const end = caret === -1 ? draft.length : caret;
  if (end <= 0 || end > draft.length || !Number.isInteger(end)) return undefined;
  const match = /(?:^|\s)(@[^\s@]{0,60}|\/[a-zA-Z]{0,16})$/.exec(draft.slice(Math.max(0, end - 63), end));
  if (!match) return undefined;
  const token = match[1];
  const start = end - token.length;
  if (start && !/\s/.test(draft[start - 1])) return undefined;
  if (end < draft.length && !/[\s，。！？；、,;!?)）]/.test(draft[end])) return undefined;
  return { kind: token[0], start, end, query: token.slice(1) };
}

export function removeTrigger(draft: string, caret: number, kind: string): string {
  const range = composerTrigger(draft, caret);
  if (!range || range.kind !== kind) return draft;
  return draft.slice(0, range.start) + draft.slice(range.end);
}

export function commandChoices(draft: string, caret: number = -1): string[] {
  const trigger = composerTrigger(draft, caret);
  if (!trigger || trigger.kind !== '/') return [];
  return ['/files  文件与记忆', '/jobs  任务进度', '/plugins  扩展管理', '/models  模型与工具', '/schedule  任务队列', '/agents  智能体']
    .filter((label: string) => label.startsWith('/' + trigger.query.toLowerCase()));
}
