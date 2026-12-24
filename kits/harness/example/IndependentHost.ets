import { Cordis } from '@codelably/cordis';
import { Cancellation, ContextProvider, Decision, Fact, FileProvider, Harness, HarnessPlugin, HostSourcesPlugin,
  Invocation, MemoryStore, Observer, TurnTask, PlanReceiver, Policy, ReplayProvider, SessionId, Ticket } from '@codelably/harness';

// 仅包含一份公开演示副本。实际接入时 list 和 read 都要按 context.session 再检查访问权限。
class DemoFiles implements FileProvider {
  async list(context: Invocation): Promise<string[]> {
    return context.signal.isCancelled() ? [] : ['release.md'];
  }
  async read(path: string, context: Invocation): Promise<string> {
    if (path !== 'release.md' || context.signal.isCancelled()) throw new Error('Unavailable');
    return '发布前检查安装包';
  }
}

class DemoContext implements ContextProvider {
  async keys(context: Invocation): Promise<string[]> { return ['build-channel']; }
  async lookup(key: string, context: Invocation): Promise<string> {
    if (key !== 'build-channel' || context.signal.isCancelled()) throw new Error('Unavailable');
    return '内测';
  }
}

class DemoPlans implements PlanReceiver {
  readonly saved: Map<string, string[]> = new Map();
  async save(steps: string[], context: Invocation): Promise<void> {
    // 生产环境应使用业务数据库唯一约束，并在同一事务中去重和保存。
    if (context.signal.isCancelled()) throw new Error('Cancelled');
    if (!this.saved.has(context.operation)) this.saved.set(context.operation, steps);
  }
}

class HostPolicy implements Policy {
  private approve: (ticket: Ticket, signal: Cancellation) => Promise<boolean>;
  constructor(approve: (ticket: Ticket, signal: Cancellation) => Promise<boolean>) { this.approve = approve; }

  permitted(ticket: Ticket): boolean {
    return ticket.plugin === 'harness-host-sources' && ticket.session.session === 'demo' &&
      ['host_read_file', 'host_read_context', 'host_save_plan'].includes(ticket.tool);
  }
  async review(ticket: Ticket, signal: Cancellation): Promise<Decision> {
    const approved = await this.approve(ticket, signal);
    return { allow: approved && !signal.isCancelled() && Date.now() < ticket.expiresAt };
  }
}

class DemoObserver implements Observer {
  private task: TurnTask;
  constructor(task: TurnTask) { this.task = task; }
  fact(event: Fact): void {
    if (event.kind === 'approval.resolved' && event.text === 'denied') this.task.cancel();
  }
  delta(turn: string, value: string): void {}
}

// 无网络、无工作台依赖。由调用方传入真实审批回调。拒绝任何一步都不保存计划。
export async function runIndependentHost(approve: (ticket: Ticket, signal: Cancellation) => Promise<boolean>): Promise<string> {
  const id: SessionId = { account: 'local', workspace: 'sample', session: 'demo' };
  const store = new MemoryStore();
  const plans = new DemoPlans();
  const model = new ReplayProvider([
    { text: '', calls: [{ id: 'file', name: 'host_read_file', arguments: '{"name":"release.md"}' }] },
    { text: '', calls: [{ id: 'data', name: 'host_read_context', arguments: '{"name":"build-channel"}' }] },
    { text: '', calls: [{ id: 'plan', name: 'host_save_plan', arguments: '{"steps":["检查内测包","记录结果"]}' }] },
    { text: '演示结束', calls: [] }
  ]);
  const host = new Cordis();
  const policy = new HostPolicy(approve);
  const runtime = new Harness(store, model, policy);
  const task = runtime.task(id, 'check-1');
  try {
    await host.mount([new HarnessPlugin(() => runtime),
      new HostSourcesPlugin({ files: new DemoFiles(), context: new DemoContext(), plans })]);
    // 回放模型固定输出三次调用。拒绝时停止后续回放，避免继续请求无关权限。
    const off = task.observe(new DemoObserver(task));
    try { await task.run('为内测准备一份发布检查计划'); }
    finally { off(); }
  } finally { await host.close(); }

  // 同一存储重新挂接，不重放模型和工具。进程重启请换用 RdbSessionStore。
  const next = new Harness(store, new ReplayProvider([]), policy);
  try {
    const restored = next.task(id, 'check-1').recover();
    return restored.status + ' · plans=' + plans.saved.size + ' · pending=' + restored.pending.length;
  } finally { await next.close(); }
}
