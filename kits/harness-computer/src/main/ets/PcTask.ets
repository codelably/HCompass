import { UIContext } from '@kit.ArkUI';
import { LLM } from '@codelably/harness-llm';
import { ActionProposal, Disclosure } from './Computer';
import { PcControl, PcInputSession } from './PcInput';
import { WindowBinding } from './OwnedWindow';

/** key 只表示业务状态，不要混入时间、版本号或随机数。只将 summary 和控件列表提交给模型。 */
export interface PcObservation {
  key: string;
  summary: string;
  complete: boolean;
  controls: PcControl[];
}

export interface PcTaskTarget {
  context: UIContext;
  name: string;
  revision: () => number;
  observe: (goal: string) => Promise<PcObservation>;
}

export interface PcTaskReview {
  preview: (step: number, data: Disclosure) => Promise<boolean>;
  requestInput: (step: number, proposal: ActionProposal) => Promise<boolean>;
  confirm: (step: number, proposal: ActionProposal) => Promise<boolean>;
}

export type PcTaskStatus = 'completed' | 'denied' | 'stale' | 'uncertain' | 'stopped' |
  'expired' | 'limit' | 'stalled' | 'handoff';

export interface PcTaskResult {
  status: PcTaskStatus;
  /** 已经由宿主验证的步数。 */
  verified: number;
}

/** 单次运行。状态和完成条件属于宿主，模型只能在本步登记的动作中做选择。 */
export class PcTask {
  private readonly client: LLM;
  private readonly target: PcTaskTarget;
  private readonly maxSteps: number;
  private running: boolean = false;
  private stopped: boolean = false;
  private verified: number = 0;
  private current?: PcInputSession;
  private reading?: WindowBinding;
  private interrupt?: (status: PcTaskStatus) => void;
  private executing: boolean = false;
  private deadline: number = 0;
  private timeout: number = -1;

  constructor(client: LLM, target: PcTaskTarget, maxSteps: number = 5) {
    if (!Number.isInteger(maxSteps) || maxSteps < 1 || maxSteps > 10) throw new Error('Invalid step limit');
    this.client = client;
    this.target = { context: target.context, name: target.name, revision: target.revision, observe: target.observe };
    this.maxSteps = maxSteps;
  }

  stop(): void { this.finish('stopped'); }

  private finish(status: PcTaskStatus): void {
    if (this.stopped) return;
    this.stopped = true;
    if (this.timeout !== -1) clearTimeout(this.timeout);
    this.timeout = -1;
    this.reading?.close();
    this.reading = undefined;
    this.current?.stop();
    this.current = undefined;
    this.interrupt?.(this.executing ? 'uncertain' : status);
    this.interrupt = undefined;
  }

  private active(): boolean {
    const now = Date.now();
    if (now >= this.deadline || now < this.deadline - 180000) this.finish('expired');
    return !this.stopped;
  }

  async run(goal: string, review: PcTaskReview): Promise<PcTaskResult> {
    if (this.running || this.stopped) throw new Error('Task already consumed');
    if (!goal.trim() || goal.length > 240) throw new Error('Invalid goal');
    this.running = true;
    this.deadline = Date.now() + 180000;
    this.timeout = setTimeout(() => this.finish('expired'), 180000);
    const interrupted = new Promise<PcTaskStatus>((resolve: (status: PcTaskStatus) => void) => {
      this.interrupt = resolve;
    });
    try {
      const status = await Promise.race([interrupted, this.drive(goal, review)]);
      return { status, verified: this.verified };
    } catch (err) {
      return { status: this.executing ? 'uncertain' : 'handoff', verified: this.verified };
    } finally { this.stop(); }
  }

  private async drive(goal: string, review: PcTaskReview): Promise<PcTaskStatus> {
    const seen = new Set<string>();
    const target = this.target;
    let windowId = -1;
    let previous = -1;
    while (this.active()) {
      // 挂起的 observe 不能在失焦后把先前状态带进新一轮。
      const binding = new WindowBinding(target.context, () => this.finish('stale'));
      this.reading = binding;
      let frame: PcObservation;
      let revision: number;
      try {
        revision = target.revision();
        if (windowId !== -1 && binding.id !== windowId) return 'stale';
        windowId = binding.id;
        if (!Number.isSafeInteger(revision) || revision < 0) return 'stale';
        frame = await target.observe(goal);
        if (!this.active() || !binding.valid() || revision !== target.revision()) return 'stale';
      } finally { binding.close(); this.reading = undefined; }
      if (!frame.key.trim() || frame.key.length > 128 || typeof frame.complete !== 'boolean') return 'handoff';
      if (previous >= 0 && (revision <= previous || seen.has(frame.key))) return 'stalled';
      if (frame.complete) return 'completed';
      if (this.verified >= this.maxSteps) return 'limit';
      if (!frame.controls.length || !frame.summary.trim()) return 'handoff';
      seen.add(frame.key);
      previous = revision;
      const step = this.verified + 1;
      const session = new PcInputSession(this.client, {
        context: target.context, name: target.name, revision: () => {
          const current = target.revision();
          return current === revision && this.active() ? current : -1;
        }, controls: frame.controls, state: frame.summary
      });
      this.current = session;
      let declined = false;
      try {
        const proposal = await session.propose(goal, async (data: Disclosure): Promise<boolean> => {
          if (!this.active()) return false;
          declined = await review.preview(step, data) !== true;
          return !declined && this.active();
        });
        if (!this.active()) return 'stopped';
        if (!proposal) return declined ? 'denied' : 'handoff';
        if (await review.requestInput(step, proposal) !== true) return 'denied';
        if (!this.active()) return 'stopped';
        const grant = await session.authorize();
        if (grant !== 'ready') return grant === 'unavailable' ? 'handoff' : grant;
        if (!this.active()) return 'stopped';
        const result = await session.execute(async (action: ActionProposal): Promise<boolean> => {
          if (await review.confirm(step, action) !== true || !this.active()) return false;
          this.executing = true;
          return true;
        });
        this.executing = false;
        if (result !== 'verified') return result;
        if (!this.active()) return 'uncertain';
        this.verified++;
      } finally {
        session.stop();
        this.current = undefined;
      }
    }
    return 'stopped';
  }
}
