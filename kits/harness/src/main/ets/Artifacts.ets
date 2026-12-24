/** Offsets and sizes use UTF-16 code units, as do the host's reference excerpts. */
export const RESULT_CAPACITY: number = 262144;
export const RESULT_TTL: number = 604800000;

export function resultParts(text: string): string[] {
  if (!text || text.length > RESULT_CAPACITY) throw new Error('Result outside capacity');
  const parts: string[] = [];
  for (let pos = 0; pos < text.length;) {
    let end = Math.min(pos + 8192, text.length);
    if (end < text.length && /[\uD800-\uDBFF]/.test(text.charAt(end - 1))) end--;
    parts.push(text.slice(pos, end));
    pos = end;
  }
  return parts;
}

function csvCell(text: string, offset: number): string {
  let row = 1;
  let col = 1;
  let quoted = false;
  let first = true;
  for (let i = 0; i < offset; i++) {
    const c = text[i];
    if (quoted) {
      if (c === '"') {
        if (text[i + 1] === '"') i++;
        else quoted = false;
      }
    } else if (c === ',') {
      col++;
      first = true;
    } else if (c === '\r' || c === '\n') {
      if (c === '\r' && text[i + 1] === '\n') i++;
      row++;
      col = 1;
      first = true;
    } else {
      quoted = first && c === '"';
      first = false;
    }
  }
  let label = '';
  while (col > 0) {
    col--;
    label = String.fromCharCode(65 + col % 26) + label;
    col = Math.floor(col / 26);
  }
  return label + row;
}

/** Location in the selected text copy, never a claim about the original layout. */
export function documentPlace(name: string, text: string, offset: number): string {
  if (!Number.isSafeInteger(offset) || offset < 0 || offset >= text.length) throw new Error('Invalid offset');
  if (/\.csv$/i.test(name)) return '单元格 ' + csvCell(text, offset);
  const prefix = text.slice(0, offset);
  const line = (prefix.match(/\r\n?|\n/g) ?? []).length + 1;
  if (/\.pdf\.txt$/i.test(name)) {
    const pages = text.slice(0, offset + 1).match(/^\[第 [0-9]+ 页\]$/gm) ?? [];
    if (pages.length) return '提取页 ' + pages[pages.length - 1].slice(1, -1);
    return '页码未定位 · 第 ' + line + ' 行';
  }
  if (/\.docx\.txt$/i.test(name)) return '提取段 ' + line;
  return '命中第 ' + line + ' 行';
}

export interface ArtifactVersion {
  id: string;
  name: string;
  digest: string;
  original: string;
  baseline: string;
  step: string;
  sources: string[];
}

export interface DeliveryReceipt {
  version: ArtifactVersion;
  action: string;
  target: string;
  approved: number;
  recorded: number;
}

export function compareOriginal(version: ArtifactVersion, original: string, digest: string): string {
  if (!version.original || !version.baseline) return '来源未关联';
  if (original !== version.original) return '所选文件并非原件';
  return version.baseline === digest ? '' : '原件已变化';
}

export function firstDifference(before: string, after: string): string {
  let i = 0;
  while (i < before.length && before[i] === after[i]) i++;
  if (i === before.length && i === after.length) return '内容相同';
  if (i && /[\uDC00-\uDFFF]/.test(before[i] ?? '')) i--;
  const line = (before.slice(0, i).match(/\r\n?|\n/g) ?? []).length + 1;
  const sample = (text: string): string => text.slice(Math.max(i - 18, 0), i + 60)
    .replace(/^[\uDC00-\uDFFF]|[\uD800-\uDBFF]$/g, '').replace(/\r\n?|\n/g, '↵') || '（空）';
  return '首处差异 · 第 ' + line + ' 行\n原件  ' + sample(before) + '\n副本  ' + sample(after);
}
