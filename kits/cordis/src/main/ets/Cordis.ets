import { EffectScope, Cleanup, Disposer } from './EffectScope';
import { ServiceKey, EventKey, CordisPlugin, PluginContext, CleanupIssue, LifecycleError, PluginInfo } from './Contracts';

type Listener = (value: Object) => void;

class Binding {
  readonly owner: string;
  readonly value: Object;
  constructor(owner: string, value: Object) {
    this.owner = owner;
    this.value = value;
  }
}

class Registry {
  readonly services: Map<Object, Binding> = new Map();
  readonly events: Map<Object, Set<Listener>> = new Map();
  closed: boolean = false;
}

class Definition {
  readonly id: string;
  readonly requires: string[];
  readonly plugin: CordisPlugin;
  constructor(plugin: CordisPlugin) {
    this.id = plugin.id;
    this.requires = plugin.requires?.slice() ?? [];
    this.plugin = plugin;
  }
}

class Context implements PluginContext {
  readonly id: string;
  readonly generation: number;
  readonly definition: Definition;
  readonly scope: EffectScope = new EffectScope();
  private registry: Registry;
  private subscriptions: Set<Disposer> = new Set();
  committed: boolean = false;

  constructor(definition: Definition, generation: number, registry: Registry) {
    this.definition = definition;
    this.id = definition.id;
    this.generation = generation;
    this.registry = registry;
    // 手动退订后也释放清理器引用，避免长会话一直持有旧监听。
    this.scope.defer(() => {
      this.subscriptions.forEach((off: Disposer) => { off(); });
    });
  }

  isActive(): boolean { return !this.registry.closed && this.scope.isActive(); }
  onCancel(handler: Disposer): void { this.scope.onCancel(handler); }
  defer(cleanup: Cleanup): void { this.scope.defer(cleanup); }

  private check(): void {
    if (!this.isActive()) throw new Error('Inactive plugin: ' + this.id);
  }

  provide<T extends Object>(key: ServiceKey<T>, value: T): void {
    this.check();
    const services = this.registry.services;
    if (services.has(key)) throw new Error('Duplicate service: ' + key.name);
    this.defer(() => { services.delete(key); });
    services.set(key, new Binding(this.id, value));
  }

  inject<T extends Object>(key: ServiceKey<T>): T {
    this.check();
    const bound = this.registry.services.get(key);
    if (!bound) throw new Error('Missing service: ' + key.name);
    if (bound.owner !== this.id && !this.definition.requires.includes(bound.owner)) {
      throw new Error(this.id + ' must require ' + bound.owner);
    }
    return bound.value as T;
  }

  on<T extends Object>(key: EventKey<T>, handler: (event: T) => void): Disposer {
    this.check();
    const events = this.registry.events;
    const group = events.get(key) ?? new Set<Listener>();
    let subscribed = true;
    const listener = (value: Object): void => {
      if (subscribed && this.isActive() && this.committed) handler(value as T);
    };
    const off = (): void => {
      if (!subscribed) return;
      subscribed = false;
      this.subscriptions.delete(off);
      group.delete(listener);
      if (group.size === 0) events.delete(key);
    };
    this.subscriptions.add(off);
    group.add(listener);
    events.set(key, group);
    return off;
  }

  emit<T extends Object>(key: EventKey<T>, event: T): Error[] {
    this.check();
    if (!this.committed) throw new Error('Cannot emit during apply: ' + this.id);
    const errors: Error[] = [];
    const batch: Listener[] = [];
    this.registry.events.get(key)?.forEach((fn: Listener) => { batch.push(fn); });
    batch.forEach((fn: Listener) => {
      try { fn(event); } catch (error) { errors.push(error as Error); }
    });
    return errors;
  }
}

function reason(error: Error): string {
  return error instanceof Error ? error.message : String(error);
}

/** 一次性快照依赖，拒绝重复、缺失和循环。输入顺序用于无依赖关系时的稳定排序。 */
function ordered(input: Definition[]): Definition[] {
  const index = new Map<string, Definition>();
  for (const item of input) {
    if (!item.id.trim() || index.has(item.id)) throw new Error('Invalid or duplicate plugin: ' + item.id);
    index.set(item.id, item);
  }
  const result: Definition[] = [];
  const done = new Set<string>();
  const path: string[] = [];
  const visit = (id: string): void => {
    if (done.has(id)) return;
    if (path.includes(id)) throw new Error('Dependency cycle: ' + path.concat([id]).join(' -> '));
    const item = index.get(id);
    if (!item) throw new Error('Missing dependency: ' + path.concat([id]).join(' -> '));
    path.push(id);
    item.requires.forEach(visit);
    path.pop();
    done.add(id);
    result.push(item);
  };
  input.forEach((item: Definition) => { visit(item.id); });
  return result;
}

/** 每个窗口、账户或工作区持有独立宿主。生命周期命令串行执行。 */
export class Cordis {
  private registry: Registry = new Registry();
  private running: Map<string, Context> = new Map();
  private serial: number = 0;
  private queue: Promise<void> = Promise.resolve();
  private closing?: Promise<CleanupIssue[]>;

  private schedule<T>(action: () => Promise<T>): Promise<T> {
    const task = this.queue.then((): Promise<T> => {
      if (this.registry.closed) throw new Error('Cordis closed');
      return action();
    });
    this.queue = task.then((): void => {}, (): void => {});
    return task;
  }

  private definitions(): Definition[] {
    const result: Definition[] = [];
    this.running.forEach((ctx: Context) => { result.push(ctx.definition); });
    return result;
  }

  list(): PluginInfo[] {
    const result: PluginInfo[] = [];
    this.running.forEach((ctx: Context) => {
      if (ctx.committed && ctx.isActive()) {
        result.push({ id: ctx.id, generation: ctx.generation, requires: ctx.definition.requires.slice() });
      }
    });
    return result;
  }

  /** 批内插件全部就绪后一起开放事件。失败只回收本批。 */
  mount(plugins: CordisPlugin[]): Promise<void> {
    const batch = plugins.map((p: CordisPlugin) => new Definition(p));
    return this.schedule<void>(async (): Promise<void> => {
      const plan = ordered(this.definitions().concat(batch));
      await this.start(plan.filter((d: Definition) => !this.running.has(d.id)));
    });
  }

  private async start(plan: Definition[]): Promise<void> {
    const created: Definition[] = [];
    try {
      for (const item of plan) {
        const ctx = new Context(item, ++this.serial, this.registry);
        this.running.set(item.id, ctx);
        created.push(item);
        await item.plugin.apply(ctx);
        if (!ctx.isActive()) throw new Error('Cancelled');
      }
      created.forEach((d: Definition) => {
        const ctx = this.running.get(d.id);
        if (ctx) ctx.committed = true;
      });
    } catch (error) {
      const issues = await this.stop(created);
      throw new LifecycleError('Mount failed at ' + created[created.length - 1].id + ': ' +
        reason(error as Error), issues);
    }
  }

  private dependents(id: string): Definition[] {
    if (!this.running.has(id)) throw new Error('Unknown plugin: ' + id);
    const selected = new Set<string>();
    selected.add(id);
    return this.definitions().filter((d: Definition) => {
      if (d.requires.some((key: string) => selected.has(key))) selected.add(d.id);
      return selected.has(d.id);
    });
  }

  private async stop(plan: Definition[]): Promise<CleanupIssue[]> {
    const issues: CleanupIssue[] = [];
    // 先冻结整棵子树，避免异步清理期间接收新事件。
    for (let i = plan.length - 1; i >= 0; i--) {
      this.running.get(plan[i].id)?.scope.cancel();
    }
    for (let i = plan.length - 1; i >= 0; i--) {
      const ctx = this.running.get(plan[i].id);
      if (!ctx) continue;
      const errors = await ctx.scope.close();
      this.running.delete(ctx.id);
      errors.forEach((error: Error) => { issues.push({ pluginId: ctx.id, error: error }); });
    }
    return issues;
  }

  unmount(id: string, cascade: boolean = false): Promise<CleanupIssue[]> {
    return this.schedule<CleanupIssue[]>(async (): Promise<CleanupIssue[]> => {
      const plan = this.dependents(id);
      if (plan.length > 1 && !cascade) throw new Error('Active dependents: ' + id);
      return this.stop(plan);
    });
  }

  /** 先校验新图。清理异常时不冒险重启，挂载失败时尝试按旧定义恢复。 */
  reload(plugin: CordisPlugin): Promise<void> {
    const replacement = new Definition(plugin);
    return this.schedule<void>(async (): Promise<void> => {
      const old = this.dependents(replacement.id);
      const next = ordered(this.definitions().map((d: Definition) => d.id === replacement.id ? replacement : d));
      const issues = await this.stop(old);
      if (issues.length > 0) throw new LifecycleError('Reload cleanup failed', issues);
      if (this.registry.closed) throw new Error('Cordis closed');
      try {
        await this.start(next.filter((d: Definition) => !this.running.has(d.id)));
      } catch (error) {
        const failure = error as LifecycleError;
        if (this.registry.closed || failure.issues.length > 0) throw failure;
        try {
          await this.start(old);
        } catch (rollback) {
          const err = rollback as LifecycleError;
          throw new LifecycleError(failure.message + ' / restore failed: ' + err.message, err.issues);
        }
        throw new LifecycleError(failure.message, [], true);
      }
    });
  }

  close(): Promise<CleanupIssue[]> {
    if (!this.closing) {
      this.registry.closed = true;
      this.closing = this.queue.then(() => this.stop(this.definitions()));
      const plan = this.definitions();
      for (let i = plan.length - 1; i >= 0; i--) {
        this.running.get(plan[i].id)?.scope.cancel();
      }
    }
    return this.closing;
  }
}
