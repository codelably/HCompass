/** 清理器可以同步执行，也可以等待异步资源释放。 */
export type Cleanup = () => void | Promise<void>;
export type Disposer = () => void;

export class EffectScope {
  private stack: Cleanup[] = [];
  private cancelled: boolean = false;
  private cancellation: Disposer[] = [];
  private errors: Error[] = [];
  private closing?: Promise<Error[]>;

  isActive(): boolean { return !this.cancelled; }

  /** 注册清理动作，传入动作本身，而非资源初始化函数。 */
  defer(cleanup: Cleanup): void {
    if (this.cancelled) throw new Error('Scope closed');
    this.stack.push(cleanup);
  }

  onCancel(handler: Disposer): void {
    if (this.cancelled) throw new Error('Scope closed');
    this.cancellation.push(handler);
  }

  /** 同步通知取消。资源清理由 close 统一等待。 */
  cancel(): void {
    if (this.cancelled) return;
    this.cancelled = true;
    while (this.cancellation.length > 0) {
      const notify = this.cancellation.pop();
      try {
        if (notify) notify();
      } catch (error) { this.errors.push(error as Error); }
    }
  }

  /** 并发或重复关闭共用同一任务，单个失败不阻断后续回收。 */
  close(): Promise<Error[]> {
    if (!this.closing) {
      this.closing = Promise.resolve().then(() => this.drain());
      this.cancel();
    }
    return this.closing;
  }

  private async drain(): Promise<Error[]> {
    while (this.stack.length > 0) {
      const cleanup = this.stack.pop();
      try {
        if (cleanup) await cleanup();
      } catch (error) { this.errors.push(error as Error); }
    }
    return this.errors.slice();
  }
}
