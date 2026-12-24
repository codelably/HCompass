import { Cancellation, ModelReply, ModelRequest, Provider } from './Contracts';

export class TurnSignal implements Cancellation {
  private stopped: boolean = false;
  private listeners: Set<() => void> = new Set();
  status: string = 'cancelled';

  isCancelled(): boolean { return this.stopped; }
  check(): void {
    if (this.stopped) throw new Error('Stopped');
  }

  onCancel(stop: () => void): () => void {
    if (this.stopped) stop();
    else this.listeners.add(stop);
    return (): void => { this.listeners.delete(stop); };
  }

  cancel(status: string = 'cancelled'): void {
    if (this.stopped) return;
    this.stopped = true;
    this.status = status;
    this.listeners.forEach((fn: () => void) => {
      try { fn(); } catch (error) { /* 不让单个回调中断取消 */ }
    });
    this.listeners.clear();
  }

  async wait<T>(task: Promise<T>): Promise<T> {
    let off: () => void = (): void => {};
    const stopped = new Promise<T>((resolve, reject) => {
      off = this.onCancel(() => { reject(new Error('Stopped')); });
    });
    try {
      const value = await Promise.race([task, stopped]);
      this.check();
      return value;
    } finally {
      off();
    }
  }
}

export class ReplayProvider implements Provider {
  private frames: ModelReply[];
  constructor(frames: ModelReply[]) { this.frames = frames.slice(); }

  async stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    const next = this.frames.shift();
    if (signal.isCancelled() || !next) throw new Error('Replay unavailable');
    if (next.text) delta(next.text);
    return next;
  }
}
