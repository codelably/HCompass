import { SummarySection, SummaryInspection, SummaryPart, SummaryVersion } from './Summaries';

export interface SummaryPin {
  id: string;
  source: number;
  start: number;
  assistant: boolean;
  phrase: string;
  conflict: string;
}

function normalizedPhrase(value: string): string {
  return value.trim().replace(/\s+/g, ' ').toLowerCase();
}

// 只报告文本命中，不推断语义。旧版本尚未覆盖的要点不计入缺失。
export function summaryPinStatus(pin: SummaryPin, through: number, text: string): string {
  if (pin.source > through) return 'pending';
  const content = normalizedPhrase(text);
  if (pin.conflict && content.includes(normalizedPhrase(pin.conflict))) return 'conflict';
  return content.includes(normalizedPhrase(pin.phrase)) ? 'matched' : 'missing';
}

export function summaryWarningCount(pins: SummaryPin[], through: number, text: string): number {
  return pins.filter((pin: SummaryPin) => {
    const status = summaryPinStatus(pin, through, text);
    return status === 'missing' || status === 'conflict';
  }).length;
}

/** 绑定到已核对的原始问答片段，存储由宿主管理。 */
export function createSummaryPin(id: string, view: SummaryInspection, part: SummaryPart,
  phrase: string, conflict: string = '', saved: SummaryPin[] = []): SummaryPin {
  const needle = phrase.trim();
  const other = conflict.trim();
  const matches = (item: SummaryPart): boolean => !item.summary && item.seq === part.seq &&
    item.start === part.start && item.end === part.end && item.assistant === part.assistant;
  const exists = view.plan.sections.some((section: SummarySection) => section.parts.some(matches)) ||
    view.book.versions.some((v: SummaryVersion) => v.sections.some((section: SummarySection) => section.parts.some(matches)));
  const offset = view.sources.get(part.seq)?.slice(part.start, part.end).indexOf(needle) ?? -1;
  if (!id.trim() || !exists || part.summary || offset < 0 || !needle || needle.length > 120 || other.length > 120 ||
    /[\r\n\u0000]/.test(needle + other) || saved.some((p: SummaryPin) => p.id === id) ||
    (other && normalizedPhrase(needle).includes(normalizedPhrase(other))) ||
    saved.some((p: SummaryPin) => normalizedPhrase(p.phrase) === normalizedPhrase(needle))) {
    throw new Error('Invalid summary pin');
  }
  return { id, source: part.seq, start: part.start + offset,
    assistant: part.assistant, phrase: needle, conflict: other };
}
