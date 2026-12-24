import { Fact, TextPreview } from './Contracts';

export interface SummaryPart {
  seq: number;
  start: number;
  end: number;
  assistant: boolean;
  summary: boolean;
  excerpt: boolean;
}

export interface SummarySection {
  parts: SummaryPart[];
  note: string;
}

export interface SummaryPlan {
  seq: number;
  base: number;
  rounds: number;
  through: number;
  covered: number;
  remaining: number;
  calls: number;
  sections: SummarySection[];
}

export interface SummaryVersion {
  answer: number;
  text: string;
  mode: string;
  parent?: number;
  through: number;
  sections: SummarySection[];
  tokens: number;
  calls: number;
}

export interface SummaryBook {
  seq: number;
  active: number;
  versions: SummaryVersion[];
}

export interface SummaryInspection {
  book: SummaryBook;
  plan: SummaryPlan;
  sources: Map<number, string>;
}

/** 从同一份日志构建版本和下一批计划。界面只能拿到实际被引用的消息正文。 */
export function inspectSummaries(rows: Fact[], rounds: number): SummaryInspection {
  const timeline = summaryTimeline(rows);
  const book = summaryBook(rows, timeline);
  const plan = planSummary(rows, rounds, timeline);
  const sources = new Map<number, string>();
  const include = (section: SummarySection): void => {
    for (const part of section.parts) {
      const event = rows[part.seq - 1];
      if (!event || (event.kind !== (part.assistant ? 'assistant.completed' : 'user.accepted') &&
        !(part.assistant && part.summary && event.kind === 'history.revised'))) {
        throw new Error('Invalid summary source');
      }
      sources.set(part.seq, event.text);
    }
  };
  plan.sections.forEach(include);
  for (const v of book.versions) v.sections.forEach(include);
  return { book, plan, sources };
}

export interface Exchange {
  questionSeq: number;
  answerSeq: number;
  summary: boolean;
  input: string;
  answer: string;
  marker?: Fact;
  through: number;
  tokens: number;
}

interface Timeline {
  current: Exchange[];
  versions: Exchange[];
  active: number;
}

// 恢复只改变历史的起点。被替代的摘要不再作为普通对话进入模型。
export function summaryTimeline(rows: Fact[]): Timeline {
  const ordinary: Exchange[] = [];
  const versions: Exchange[] = [];
  let active: Exchange | undefined;
  let input: Fact | undefined;
  let answer: Fact | undefined;
  let marker: Fact | undefined;
  let tokens = 0;
  for (const event of rows) {
    if (event.kind === 'history.revised') {
      if (!active || active.answerSeq !== Number(event.operation)) throw new Error('Invalid revision parent');
      active = { input: active.input, questionSeq: active.questionSeq, answer: event.text, answerSeq: event.seq,
        summary: true, marker: event, through: active.through, tokens: 0 };
      versions.push(active);
    } else if (event.kind === 'history.restored') {
      const target = Number(event.text);
      active = target === 0 ? undefined : versions.find((v: Exchange) => v.answerSeq === target);
      if (target !== 0 && !active) throw new Error('Invalid summary version');
    } else if (event.kind === 'user.accepted') {
      input = event;
      answer = undefined;
      marker = undefined;
      tokens = 0;
    } else if (event.kind === 'assistant.completed') answer = event;
    else if (event.kind === 'history.summary') marker = event;
    else if (event.kind === 'model.usage') tokens += Number(event.text);
    else if (event.kind === 'turn.closed') {
      if (event.text === 'completed' && input?.turn === event.turn && answer?.turn === event.turn && answer.text) {
        const summary = marker?.turn === event.turn;
        const pair: Exchange = { input: input.text, answer: answer.text, questionSeq: input.seq, answerSeq: answer.seq,
          summary, marker, tokens, through: summary && marker?.operation ? Number(marker.operation) : input.seq - 1 };
        if (summary) {
          versions.push(pair);
          active = pair;
        } else ordinary.push(pair);
      }
      input = undefined;
      answer = undefined;
      marker = undefined;
    }
  }
  const cutoff = active?.through ?? 0;
  const current = active ? [active].concat(ordinary.filter((pair: Exchange) => pair.answerSeq > cutoff)) : ordinary;
  return { current, versions, active: active?.answerSeq ?? 0 };
}

export function summaryBook(rows: Fact[], timeline: Timeline = summaryTimeline(rows)): SummaryBook {
  const versions: SummaryVersion[] = [];
  const byAnswer = new Map<number, SummaryVersion>();
  for (const v of timeline.versions) {
    if (v.marker?.kind === 'history.revised') {
      const parent = byAnswer.get(Number(v.marker.operation));
      if (!parent) throw new Error('Invalid revision parent');
      const revision: SummaryVersion = { answer: v.answerSeq, text: v.answer, parent: parent.answer, mode: 'manual',
        through: parent.through, sections: parent.sections, tokens: 0, calls: 0 };
      versions.push(revision);
      byAnswer.set(v.answerSeq, revision);
      continue;
    }
    const data = v.marker?.text ?? 'ready';
    const sections: SummarySection[] = data === 'ready' ? [] : JSON.parse(data) as SummarySection[];
    const mode = data === 'ready' ? 'legacy' : v.marker?.operation ? 'segments' : 'window';
    const version: SummaryVersion = { answer: v.answerSeq, text: v.answer, mode, through: v.through, sections, tokens: v.tokens,
      calls: sections.length > 1 ? sections.length + 1 : 1 };
    versions.push(version);
    byAnswer.set(v.answerSeq, version);
  }
  return { seq: rows.length, active: timeline.active, versions };
}

// 窗口摘要仅记录本次实际带入的事件和摘录范围，不复制原文。
export function windowBasis(history: TextPreview, rows: Fact[]): SummarySection[] {
  const parts: SummaryPart[] = [];
  for (let i = 0; i < history.messages.length; i++) {
    const source = history.sources[Math.floor(i / 2)];
    const assistant = i % 2 === 1;
    const seq = assistant ? source.answer : source.question;
    const body = history.messages[i].content;
    const shown = source.excerpt ? body.slice(body.indexOf('] ') + 2) : body;
    const excerpt = shown !== rows[seq - 1].text;
    parts.push({ seq, start: 0, end: excerpt ? Math.max(0, shown.length - 1) : shown.length,
      assistant, summary: source.summary, excerpt });
  }
  return [{ parts, note: '' }];
}

const PART_LIMIT = 14000;
const MAX_SECTIONS = 8;

function appendSource(sections: SummarySection[], seq: number, value: string, assistant: boolean, summary: boolean): void {
  let start = 0;
  while (start < value.length) {
    let section = sections[sections.length - 1];
    let room = PART_LIMIT;
    for (const part of section.parts) room -= part.end - part.start;
    if (room < 2) {
      section = { parts: [], note: '' };
      sections.push(section);
      room = PART_LIMIT;
    }
    let end = Math.min(start + room, value.length);
    if (end < value.length && /[\uD800-\uDBFF]/.test(value.charAt(end - 1))) end--;
    section.parts.push({ seq, start, end, assistant, summary, excerpt: false });
    start = end;
  }
}

/** 一批只在完整对话边界停止，未覆盖的轮次仍然留在历史中。 */
export function planSummary(rows: Fact[], rounds: number, timeline: Timeline = summaryTimeline(rows)): SummaryPlan {
  if (rounds !== 1 && rounds !== 6) throw new Error('Invalid segment size');
  const sections: SummarySection[] = [];
  let covered = 0;
  let through = 0;
  let count = 0;
  for (const turn of timeline.current) {
    const previous = sections.length;
    const length = previous ? sections[previous - 1].parts.length : 0;
    if (!previous || count >= rounds) {
      sections.push({ parts: [], note: '' });
      count = 0;
    }
    appendSource(sections, turn.questionSeq, turn.input, false, turn.summary);
    appendSource(sections, turn.answerSeq, turn.answer, true, turn.summary);
    if (sections.length > MAX_SECTIONS) {
      sections.length = previous;
      if (previous) sections[previous - 1].parts.length = length;
      break;
    }
    count = sections.length > previous ? 1 : count + 1;
    if (!turn.summary) { covered++; through = turn.answerSeq; }
  }
  if (!covered) sections.length = 0;
  const remaining = timeline.current.length - (timeline.active ? 1 : 0) - covered;
  return { seq: rows.length, base: timeline.active, rounds, through, covered, remaining, sections,
    calls: sections.length > 1 ? sections.length + 1 : sections.length };
}

export function segmentBody(section: SummarySection, rows: Fact[]): string {
  return section.parts.map((part: SummaryPart): string =>
    (part.summary ? '上版摘要 · ' : '') + (part.assistant ? '助手' : '用户') + ' #' + part.seq + '\n' +
    rows[part.seq - 1].text.slice(part.start, part.end)).join('\n\n');
}
