import { Fact } from './Contracts';
import { estimateTextTokens } from './TurnRunner';

export interface ProjectManifest {
  schema: number;
  name: string;
  root: string;
}

export function projectRoot(value: string): string {
  if (value === '.') return value;
  const parts = value.split('/');
  if (value.length > 180 || parts.length > 9 || !parts.every((p: string) =>
    /^[a-zA-Z0-9_\u3400-\u9fff][a-zA-Z0-9_. \u3400-\u9fff-]{0,63}$/.test(p) &&
    !p.includes('..') && !/[. ]$/.test(p) &&
    !['node_modules', 'oh_modules', 'build', 'dist', 'target', 'signature'].includes(p.toLowerCase()))) {
    throw new Error('Invalid copy path');
  }
  return value;
}

/** 便携清单只描述项目结构，不能指定内部 ID、工作站、服务、文件或凭据。 */
export function readProjectManifest(json: string): ProjectManifest {
  if (json.length > 2048) throw new Error('Manifest too long');
  const data = JSON.parse(json) as ProjectManifest;
  if (!data || data.schema !== 1 || Object.keys(data).length !== 3 || typeof data.name !== 'string' ||
    !data.name.trim() || data.name.trim().length > 40 || /[\x00-\x1f\u202a-\u202e\u2066-\u2069]/.test(data.name) ||
    typeof data.root !== 'string') throw new Error('Invalid manifest');
  return { schema: 1, name: data.name.trim(), root: projectRoot(data.root) };
}

export interface ProjectRule {
  path: string;
  text: string;
  tokens: number;
  included: boolean;
}

export function ruleBlock(path: string, text: string): string {
  return '\n\n【项目指令 · ' + path + '】仅用于本轮任务，不授予工具和文件权限。\n' + text;
}

/** 只读取给定相对目录及其祖先，并在授权根处停止。超预算时逐份保留或排除。 */
export function projectRules(root: string, directory: string, budget: number,
  read: (name: string) => string | undefined): ProjectRule[] {
  projectRoot(root);
  projectRoot(directory);
  if (!Number.isSafeInteger(budget) || budget < 0 || (root !== '.' && directory !== root &&
    !directory.startsWith(root + '/'))) throw new Error('Outside approved root');
  const parts = directory === '.' ? [] : directory.split('/');
  const result: ProjectRule[] = [];
  let remaining = budget;
  for (let depth = root === '.' ? 0 : root.split('/').length; depth <= parts.length; depth++) {
    const path = parts.slice(0, depth).concat(['AGENTS.md']).join('/');
    const text = read(path);
    if (!text?.trim()) continue;
    const tokens = estimateTextTokens(ruleBlock(path, text));
    const included = tokens <= remaining;
    if (included) remaining -= tokens;
    result.push({ path, text, tokens, included });
  }
  return result;
}

export interface SessionMatch {
  session: string;
  title: string;
  seq: number;
  turn: string;
  role: string;
  text: string;
}

/** 只允许从公开的用户消息和最终回答建立索引。 */
export function visibleMessage(session: string, title: string, event: Fact): SessionMatch | undefined {
  if (event.schema !== 1 || !Number.isSafeInteger(event.seq) || event.seq < 1 || !event.turn ||
    !['user.accepted','assistant.completed'].includes(event.kind) || !event.text.trim()) return undefined;
  return { session, title, seq: event.seq, turn: event.turn,
    role: event.kind === 'user.accepted' ? '用户' : '助手', text: event.text };
}

export function messageExcerpt(text: string, query: string): string {
  const start = Math.max(0, text.toLowerCase().indexOf(query.toLowerCase()) - 28);
  return (start ? '…' : '') + text.slice(start, start + 140).replace(/\s+/g, ' ') +
    (start + 140 < text.length ? '…' : '');
}

export function exportDialogue(title: string, events: Fact[], sequences: number[]): string {
  const selected = new Set<number>(sequences);
  if (!selected.size || selected.size > 100) throw new Error('Choose messages');
  const parts: string[] = [];
  for (const event of events) {
    if (!selected.has(event.seq)) continue;
    const match = visibleMessage('', title, event);
    if (!match) throw new Error('Hidden event');
    parts.push('## ' + match.role + ' · #' + match.seq + '\n\n' + match.text);
    selected.delete(event.seq);
  }
  if (selected.size) throw new Error('Message removed');
  return '# ' + title + '\n\n' + parts.join('\n\n');
}

export function queryDialogue(session: string, title: string, events: Fact[], query: string): SessionMatch[] {
  const needle = query.trim().toLowerCase();
  const matches: SessionMatch[] = [];
  for (const event of events) {
    const row = visibleMessage(session, title, event);
    if (row && row.text.toLowerCase().includes(needle)) matches.push(row);
  }
  return matches;
}
