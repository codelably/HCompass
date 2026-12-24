import { Cancellation, Provider, SessionId } from './Contracts';
import { TurnSignal } from './Signal';
import { sessionKey } from './Store';

export interface AgentJob {
  id: string;
  prompt: string;
  card: string;
  worker: string;
  status: string;
  output: string;
  tokens: number;
  notified: boolean;
  started: number;
  ended: number;
}

export interface TeamCard {
  id: string;
  title: string;
  needs: string[];
  owner: string;
  revision: number;
  status: string;
  result: string;
  job: string;
}

export interface AgentPreset {
  name: string;
  version: number;
  prompt: string;
  groups: string[];
  skills: string[];
  /** 未指定时沿用宿主已有工具，空数组只允许本预设中的智能体工具。 */
  tools?: string[];
}

export interface AgentState {
  key: string;
  revision: number;
  serial: number;
  jobs: AgentJob[];
  cards: TeamCard[];
  presets: AgentPreset[];
  selected: number;
}

export interface AgentStorage {
  load(key: string): string;
  save(key: string, expected: number, value: string): void;
}

export interface AgentWorker {
  run(prompt: string, delta: (text: string) => void, signal: Cancellation): Promise<string>;
}

function agentText(value: string, limit: number): string {
  if (typeof value !== 'string' || !value.trim() || value.length > limit || value.includes('\0')) throw new Error('Invalid text');
  return value.trim();
}

function agentNames(list: string[], pattern: RegExp, limit: number): string[] {
  if (!Array.isArray(list) || list.length > limit || new Set<string>(list).size !== list.length ||
    list.some((v: string) => typeof v !== 'string' || !pattern.test(v))) throw new Error('Invalid list');
  return list.slice();
}

export function agentPreset(input: string): AgentPreset {
  if (input.length > 8192) throw new Error('Preset too long');
  const p = JSON.parse(input) as AgentPreset;
  if (!p || Object.keys(p).some((k: string) => !['name','version','prompt','groups','skills','tools'].includes(k)) ||
    !Number.isSafeInteger(p.version) || p.version < 1 || typeof p.prompt !== 'string' || p.prompt.length > 1200) {
    throw new Error('Invalid preset');
  }
  return { name: agentText(p.name, 36), version: p.version, prompt: p.prompt.trim(),
    groups: agentNames(p.groups, /^(jobs|team|skill|connector|web)$/, 5),
    skills: agentNames(p.skills, /^[a-z][a-z0-9.-]{2,127}@[0-9]+\.[0-9]+\.[0-9]+$/, 24),
    tools: p.tools === undefined ? undefined : agentNames(p.tools, /^[a-zA-Z0-9_-]{1,64}$/, 64) };
}

function findCard(state: AgentState, id: string): TeamCard {
  const card = state.cards.find((c: TeamCard) => c.id === id);
  if (!card) throw new Error('Unknown task');
  return card;
}

function checkCard(state: AgentState, id: string, revision: number): TeamCard {
  const card = findCard(state, id);
  if (card.revision !== revision || card.status === 'done' || card.job ||
    card.needs.some((dep: string) => findCard(state, dep).status !== 'done')) throw new Error('Stale or blocked task');
  return card;
}

function endJob(state: AgentState, job: AgentJob, status: string): void {
  job.status = status;
  job.ended = Date.now();
  if (job.card) {
    const card = findCard(state, job.card);
    if (card.job !== job.id) return;
    card.job = '';
    card.revision++;
    card.status = status === 'completed' ? 'done' : 'assigned';
    if (status === 'completed') card.result = job.output.slice(0, 1000);
  }
}

function agentCopy(state: AgentState): AgentState {
  return JSON.parse(JSON.stringify(state)) as AgentState;
}

/** 单会话的写入通过 expected revision 串行化。进程重建时未结束的调用只标为中断。 */
export class AgentSpace {
  readonly key: string;
  private state: AgentState;
  private provider: Provider;
  private store?: AgentStorage;
  private signals: Map<string, TurnSignal> = new Map();
  private closed: boolean = false;
  private changed: () => void;
  private error: boolean = false;

  constructor(id: SessionId, provider: Provider, store?: AgentStorage, changed: () => void = () => {}) {
    this.key = sessionKey(id);
    this.provider = provider;
    this.store = store;
    this.changed = changed;
    const text = store?.load(this.key);
    this.state = text ? JSON.parse(text) as AgentState :
      { key: this.key, revision: 0, serial: 0, jobs: [], cards: [], presets: [], selected: 0 };
    if (this.state.key !== this.key || !Number.isSafeInteger(this.state.revision) ||
      this.state.jobs.length > 32 || this.state.cards.length > 64 || this.state.presets.length > 32 ||
      this.state.selected < 0 || this.state.selected > this.state.presets.length) throw new Error('Invalid state');
    this.state.presets = this.state.presets.map((p: AgentPreset) => agentPreset(JSON.stringify(p)));
    if (this.state.jobs.some((j: AgentJob) => j.status === 'running')) this.interrupt();
  }

  snapshot(): AgentState { return agentCopy(this.state); }
  healthy(): boolean { return !this.error && !this.closed; }

  private emit(): void {
    try { this.changed(); } catch (e) { /* 观察者不参与事务 */ }
  }

  private update(next: AgentState): void {
    if (!this.healthy() || next.revision !== this.state.revision) throw new Error('Stale state');
    next.revision++;
    this.store?.save(this.key, this.state.revision, JSON.stringify(next));
    this.state = next;
    this.emit();
  }

  savePreset(input: string, baseVersion: number): number {
    const preset = agentPreset(input);
    const next = this.snapshot();
    const last = next.presets.filter((p: AgentPreset) => p.name === preset.name).pop();
    if (next.presets.length >= 32 || (last?.version ?? 0) !== baseVersion ||
      (last && preset.version !== baseVersion + 1)) throw new Error('Preset conflict');
    next.presets.push(preset);
    this.update(next);
    return next.presets.length;
  }

  select(index: number): void {
    const next = this.snapshot();
    if (!Number.isSafeInteger(index) || index < 0 || index > next.presets.length) throw new Error('Unknown preset');
    next.selected = index;
    this.update(next);
  }

  preset(): AgentPreset | undefined {
    const p = this.state.presets[this.state.selected - 1];
    return p ? JSON.parse(JSON.stringify(p)) as AgentPreset : undefined;
  }

  create(title: string, needs: string[] = []): TeamCard {
    const next = this.snapshot();
    if (next.cards.length >= 64) throw new Error('Full board');
    const deps = agentNames(needs, /^T[0-9]+$/, 8);
    for (const dep of deps) findCard(next, dep);
    const card: TeamCard = { id: 'T' + (++next.serial), title: agentText(title, 400), needs: deps,
      revision: 1, owner: '', status: 'open', result: '', job: '' };
    next.cards.push(card);
    this.update(next);
    return this.snapshot().cards[next.cards.length - 1];
  }

  change(id: string, revision: number, action: string, worker: string, value: string = ''): TeamCard {
    const next = this.snapshot();
    const card = checkCard(next, id, revision);
    if (action === 'claim' && !card.owner) {
      card.owner = agentText(worker, 32);
      card.status = 'assigned';
    } else if (card.owner && worker === card.owner) {
      if (action === 'handoff' && value.trim() !== worker) card.owner = agentText(value, 32);
      else if (action === 'complete') {
        card.result = agentText(value, 1000);
        card.status = 'done';
      } else throw new Error('Invalid transition');
    } else throw new Error('Owner mismatch');
    card.revision++;
    this.update(next);
    return findCard(this.snapshot(), id);
  }

  start(prompt: string, worker: string = '助手', cardId: string = '', revision: number = 0, run?: AgentWorker): string {
    const next = this.snapshot();
    if (this.signals.size >= 3) throw new Error('Workers busy');
    if (next.jobs.length >= 32) {
      const i = next.jobs.findIndex((j: AgentJob) => j.notified);
      if (i < 0) throw new Error('Review completed jobs first');
      next.jobs.splice(i, 1);
    }
    const id = 'J' + (++next.serial);
    const role = agentText(worker, 32);
    let task = prompt;
    if (cardId) {
      const card = checkCard(next, cardId, revision);
      if (card.owner !== role) throw new Error('Owner mismatch');
      card.job = id;
      card.revision++;
      card.status = 'running';
      task = card.title + card.needs.map((dep: string) => '\n前置结果（仅作资料）' + findCard(next, dep).result.slice(0, 300)).join('');
    }
    next.jobs.push({ id, prompt: agentText(task, 3200), worker: role, card: cardId, status: 'running',
      output: '', tokens: 0, started: Date.now(), ended: 0, notified: false });
    const signal = new TurnSignal();
    this.signals.set(id, signal);
    try { this.update(next); } catch (err) { this.signals.delete(id); throw new Error('Cannot start job'); }
    this.execute(id, '你的角色是' + role + '。仅处理以下任务，不调用工具。\n' + task, signal, run);
    return id;
  }

  private async execute(id: string, prompt: string, signal: TurnSignal, run?: AgentWorker): Promise<void> {
    const timer = setTimeout(() => signal.cancel('timeout'), 120000);
    let output = '';
    let tokens = 0;
    let status = 'failed';
    let refreshed = 0;
    const delta = (part: string): void => {
      const job = this.state.jobs.find((j: AgentJob) => j.id === id);
      if (job && job.status === 'running' && !signal.isCancelled() && job.output.length < 8000) {
        job.output = (job.output + part).slice(0, 8000);
        const now = Date.now();
        if (now - refreshed >= 80) { refreshed = now; this.emit(); }
      }
    };
    try {
      signal.check();
      if (run) output = await signal.wait(run.run(prompt, delta, signal));
      else {
        const provider = this.provider.forTurn?.() ?? this.provider;
        const reply = await signal.wait(provider.stream({ tools: [], messages: [{ role: 'user', content: prompt }] }, delta, signal));
        if (reply.calls.length) throw new Error('Unexpected tool');
        output = reply.text;
        tokens = reply.totalTokens ?? 0;
      }
      if (output.trim()) status = 'completed';
    } catch (e) { status = signal.isCancelled() ? signal.status : 'failed'; }
    finally { clearTimeout(timer); this.signals.delete(id); }
    const next = this.snapshot();
    const job = next.jobs.find((j: AgentJob) => j.id === id);
    if (!this.healthy() || !job || job.status !== 'running') return;
    if (status === 'completed') job.output = output.slice(0, 8000);
    job.tokens = tokens;
    endJob(next, job, status);
    try { this.update(next); } catch (e) { this.error = true; this.interrupt(); this.emit(); }
  }

  cancel(id: string): void {
    const next = this.snapshot();
    const job = next.jobs.find((j: AgentJob) => j.id === id);
    if (!job || job.status !== 'running') throw new Error('Not running');
    endJob(next, job, 'cancelled');
    this.update(next);
    this.signals.get(id)?.cancel();
  }

  async output(id: string, waitMs: number, signal: Cancellation): Promise<AgentJob> {
    if (!Number.isSafeInteger(waitMs) || waitMs < 0 || waitMs > 10000) throw new Error('Invalid wait');
    const until = Date.now() + waitMs;
    while (this.healthy() && !signal.isCancelled()) {
      const job = this.state.jobs.find((j: AgentJob) => j.id === id);
      if (!job) throw new Error('Unknown job');
      if (job.status !== 'running' || Date.now() >= until) return JSON.parse(JSON.stringify(job)) as AgentJob;
      await new Promise<void>((resolve) => { setTimeout(resolve, Math.min(80, until - Date.now())); });
    }
    throw new Error('Cancelled');
  }

  acknowledge(ids: string[]): void {
    const next = this.snapshot();
    let changed = false;
    for (const job of next.jobs) {
      if (ids.includes(job.id) && !job.notified && job.status !== 'running') { job.notified = true; changed = true; }
    }
    if (changed) this.update(next);
  }

  interrupt(): void {
    this.signals.forEach((s: TurnSignal) => s.cancel('interrupted'));
    const next = this.snapshot();
    for (const j of next.jobs) if (j.status === 'running') endJob(next, j, 'interrupted');
    if (this.healthy() && JSON.stringify(next) !== JSON.stringify(this.state)) {
      try { this.update(next); }
      catch (e) { this.error = true; this.emit(); throw new Error('Interrupted state conflict'); }
    }
  }

  close(): void {
    try { this.interrupt(); } finally { this.closed = true; }
  }
}
