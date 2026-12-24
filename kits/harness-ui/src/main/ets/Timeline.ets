import type { ChatLine, LineSource } from './Chat';

// 仅折叠相邻工具记录。审批、用户输入与回复始终保留各自的边界。
export function transcriptRows(feed: LineSource): ChatLine[] {
  const rows: ChatLine[] = [];
  let steps: string[] = [];
  for (let i = 0; i < feed.totalCount(); i++) {
    const line = feed.getData(i);
    if (line.kind !== 'tool' && line.kind !== 'saved') {
      steps = [];
      rows.push(line);
      continue;
    }
    steps.push(line.text);
    if (steps.length > 1) rows.pop();
    rows.push({ id: line.id, kind: line.kind, text: line.text, steps });
  }
  return rows;
}
