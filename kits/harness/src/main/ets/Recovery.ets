import { HttpStatusError } from '@codelably/harness-llm';
import { Message, ModelReply, Provider, RecoveryPolicy, ToolSpec } from './Contracts';
import { TurnSignal } from './Signal';

const transientCodes: number[] = [408, 429, 500, 502, 503, 504];

export function checkedRecovery(value: RecoveryPolicy = {}): RecoveryPolicy {
  const retries = value.retries ?? 0;
  const delay = value.delayMs ?? 1000;
  const codes = value.retryStatuses ?? transientCodes;
  const timeout = value.toolTimeoutMs;
  const repeats = value.repeatThreshold ?? 0;
  if (!Number.isSafeInteger(retries) || retries < 0 || retries > 4 ||
    !Number.isSafeInteger(delay) || delay < 1 || delay > 30000 ||
    !Number.isSafeInteger(repeats) || repeats < 0 || repeats === 1 || repeats > 128 ||
    (timeout !== undefined && (!Number.isSafeInteger(timeout) || timeout < 1 || timeout > 2147483647)) ||
    !Array.isArray(codes) || codes.some((code: number) => !transientCodes.includes(code))) {
    throw new Error('Invalid recovery policy');
  }
  return { retries, delayMs: delay, retryStatuses: codes.slice(), recoverContext: value.recoverContext === true,
    toolTimeoutMs: timeout, repeatThreshold: repeats };
}

/** 仅存活于一次 TurnRunner。重试永远不重新进入工具执行或审批循环。 */
export class Recovery {
  private policy: RecoveryPolicy;
  private signal: TurnSignal;
  private event: (kind: string, detail: string) => void;
  private estimate: (history: Message[]) => number;
  private used: number = 0;
  private reduced: boolean = false;
  private previous: string = '';
  private repeated: number = 0;
  private recent: string[] = [];
  stalled: boolean = false;

  constructor(policy: RecoveryPolicy, signal: TurnSignal, event: (kind: string, detail: string) => void,
    estimate: (history: Message[]) => number) {
    this.estimate = estimate;
    this.policy = policy;
    this.signal = signal;
    this.event = event;
  }

  private async pause(ms: number): Promise<void> {
    this.signal.check();
    let timer = -1;
    try {
      await this.signal.wait(new Promise<void>((resolve) => { timer = setTimeout(() => resolve(), ms); }));
    } finally { clearTimeout(timer); }
  }

  async request(provider: Provider, messages: Message[], tools: ToolSpec[], question: Message | undefined,
    delta: (text: string) => void, check?: () => void): Promise<ModelReply> {
    let recovering = false;
    while (true) {
      this.signal.check();
      check?.();
      let emitted = false;
      let open = true;
      let reply: ModelReply;
      try {
        reply = await this.signal.wait(provider.stream({ messages, tools }, (text: string) => {
          if (!open || this.signal.isCancelled() || !text) return;
          emitted = true;
          delta(text);
        }, this.signal));
      } catch (err) {
        open = false;
        this.signal.check();
        if (!(err instanceof HttpStatusError) || emitted) throw err as Error;
        if (err.contextOverflow) {
          const past = question ? messages.indexOf(question) : 0;
          if (this.reduced || !this.policy.recoverContext || question?.image || past < 2 || past % 2 !== 0) {
            this.event('model.context_limit', question?.image ? 'image' : 'input');
            throw err;
          }
          // 历史窗口始终以完整的问答对开始，当前问题及其后的工具链保持原样。
          const removed = Math.ceil(past / 4);
          this.reduced = true;
          const before = this.estimate(messages.slice(0, past));
          const after = this.estimate(messages.slice(removed * 2, past));
          this.event('history.reduced', removed + '/' + before + '/' + after);
          messages.splice(0, removed * 2);
        } else {
          if (question?.image || !this.policy.retryStatuses?.includes(err.status)) {
            this.event('model.rejected', err.status.toString());
            throw err;
          }
          if (this.used >= (this.policy.retries ?? 0)) {
            this.event(this.used ? 'model.exhausted' : 'model.rejected', err.status.toString());
            throw err;
          }
          const delay = Math.min(30000, (this.policy.delayMs ?? 1000) * Math.pow(2, this.used));
          this.used++;
          this.event('model.retry', err.status + '/' + this.used + '/' + delay);
          await this.pause(delay);
          this.signal.check();
          this.event('model.retrying', this.used.toString());
        }
        recovering = true;
        continue;
      } finally { open = false; }
      this.signal.check();
      if (recovering) this.event('model.recovered', '');
      this.signal.check();
      return reply;
    }
  }

  async invoke(start: () => Promise<string>): Promise<string> {
    const limit = this.policy.toolTimeoutMs;
    if (limit === undefined) return this.signal.wait(start());
    const timer = setTimeout(() => { this.signal.cancel('tool_timeout'); }, limit);
    try {
      return await this.signal.wait(start());
    } finally {
      clearTimeout(timer);
      if (this.signal.status === 'tool_timeout') this.event('tool.timeout', limit.toString());
    }
  }

  result(name: string, input: string, output: string, polling: boolean): string {
    const visible = output.slice(0, 2048);
    const threshold = this.policy.repeatThreshold ?? 0;
    if (polling || !threshold) {
      this.recent = [];
      this.previous = '';
      this.repeated = 0;
      return visible;
    }
    const key = JSON.stringify([name, input, output]);
    // 只保留本轮有限窗口，精确比较完整输出。轮询或超长返回会打断序列。
    if (key.length > 32768) this.recent = [];
    else {
      this.recent.push(key);
      if (this.recent.length > threshold * 4) this.recent.shift();
      for (let size = 2; size <= 4 && size * threshold <= this.recent.length; size++) {
        const tail = this.recent.slice(-size * threshold);
        if (new Set<string>(tail).size > 1 && tail.every((value: string, i: number) => value === tail[i % size])) {
          this.stalled = true;
          this.event('tool.cycle', size + ' × ' + threshold);
          throw new Error('Tool cycle');
        }
      }
    }
    this.repeated = this.previous === key ? this.repeated + 1 : 1;
    this.previous = key;
    if (this.repeated < threshold) return visible;
    if (this.repeated === threshold) this.event('tool.repeat', threshold.toString());
    return visible + '\n[运行提示] 连续调用的参数和结果没有变化，请利用已有结果、改变方法或向用户说明阻塞原因。';
  }
}
