import { ProjectEdit } from './Project';

export interface SourceWindow {
  name: string;
  line: number;
  from: number;
  to: number;
  start: number;
  content: string;
  digest: string;
  editable: boolean;
}

export interface ScopedEdit {
  offset: number;
  edit: ProjectEdit;
}

export interface SourcePoint { line: number; column: number; }

export function issuePoint(issues: string[], index: number): SourcePoint | undefined {
  for (const issue of issues) {
    const match = /^变更文件 #(\d+) · 第 (\d+) 行，第 (\d+) 列 · /.exec(issue);
    if (match && Number(match[1]) === index && Number(match[2]) > 0) {
      return { line: Number(match[2]), column: Number(match[3]) };
    }
  }
  return undefined;
}

// 保留原始换行。诊断中的序号只能定位既有变更，不能提供文件路径。
export function sourceWindow(name: string, text: string, digest: string, line: number, editable: boolean): SourceWindow {
  const lines = text.split('\n');
  if (!Number.isSafeInteger(line) || line < 1 || line > lines.length) throw new Error('Invalid line');
  let from = Math.max(1, line - 3);
  let to = Math.min(lines.length, line + 3);
  let content = lines.slice(from - 1, to).join('\n');
  while (content.length > 1800 && from < to) {
    if (line - from > to - line) from++;
    else to--;
    content = lines.slice(from - 1, to).join('\n');
  }
  if (content.length > 1800 || !content.trim()) throw new Error('Invalid context');
  const start = from === 1 ? 0 : lines.slice(0, from - 1).join('\n').length + 1;
  return { name, line, from, to, start, content, digest, editable };
}

export function relatedCopies(view: SourceWindow, names: string[]): string[] {
  const result: string[] = [];
  const imports = /(?:from\s*|import\s*(?:\(\s*)?)['"](\.[^'"]+)['"]/g;
  let match = imports.exec(view.content);
  while (match) {
    const parts = view.name.split('/').slice(0, -1);
    let valid = true;
    for (const segment of match[1].split('/')) {
      if (segment === '..') {
        if (!parts.length) valid = false;
        parts.pop();
      } else if (segment !== '.') parts.push(segment);
    }
    const target = parts.join('/');
    if (valid) {
      for (const path of names) {
        if (path === target || ['.ets', '.ts', '.js', '/Index.ets', '/index.ts'].some((ext: string) => target + ext === path)) {
          if (!result.includes(path)) result.push(path);
        }
      }
    }
    match = imports.exec(view.content);
  }
  return result;
}

interface Span { start: number; end: number; insert: string; }

function changedSpan(base: string, result: string): Span {
  let start = 0;
  let end = base.length;
  let tail = result.length;
  while (start < end && start < tail && base[start] === result[start]) start++;
  while (end > start && tail > start && base[end - 1] === result[tail - 1]) { end--; tail--; }
  if (start && /[\uD800-\uDBFF]/.test(base.charAt(start - 1))) start--;
  if (/[\uDC00-\uDFFF]/.test(base.charAt(end))) { end++; tail++; }
  return { start, end, insert: result.slice(start, tail) };
}

// v1 只接受一次唯一替换。跨片段时将未更改的中间文本一起放进锚点。
export function compactEdit(name: string, base: string, result: string): ProjectEdit {
  if (base === result || !base.trim()) throw new Error('Empty delta');
  const diff = changedSpan(base, result);
  for (let padding = 0; padding <= 2048; padding = padding ? padding * 2 : 1) {
    let left = Math.max(0, diff.start - padding);
    let right = Math.min(base.length, diff.end + padding);
    if (/[\uDC00-\uDFFF]/.test(base.charAt(left))) left--;
    if (/[\uDC00-\uDFFF]/.test(base.charAt(right))) right++;
    const oldText = base.slice(left, right);
    const newText = base.slice(left, diff.start) + diff.insert + base.slice(diff.end, right);
    if (oldText.length > 2000 || newText.length > 4000) break;
    if (oldText.trim() && base.indexOf(oldText) === base.lastIndexOf(oldText)) return { name, oldText, newText };
  }
  throw new Error('Ambiguous or oversized delta');
}

export interface MergeResult { conflict: boolean; result: string; }

// 每侧按一段连续差异保守比较。相邻插入点有歧义时留给用户。
export function threeWay(base: string, local: string, incoming: string): MergeResult {
  if (incoming === base || incoming === local) return { conflict: false, result: local };
  if (local === base) return { conflict: false, result: incoming };
  const a = changedSpan(base, local);
  const b = changedSpan(base, incoming);
  const first = a.start <= b.start ? a : b;
  const last = a.start <= b.start ? b : a;
  if (first.end >= last.start) return { conflict: true, result: '' };
  return { conflict: false, result: base.slice(0, first.start) + first.insert +
    base.slice(first.end, last.start) + last.insert + base.slice(last.end) };
}

export interface MergeDraft {
  name: string;
  base: string;
  local: string;
  incoming: string;
  result: string;
  conflict: boolean;
}
