import { Cleanup, Disposer } from './EffectScope';

/** 契约双方共享同一个键对象。name 用于诊断，不参与身份比较。 */
export class ServiceKey<T extends Object> {
  readonly name: string;
  constructor(name: string) { this.name = name; }
}

export class EventKey<T extends Object> {
  readonly name: string;
  constructor(name: string) { this.name = name; }
}

export interface PluginContext {
  readonly id: string;
  readonly generation: number;
  isActive(): boolean;
  onCancel(handler: Disposer): void;
  defer(cleanup: Cleanup): void;
  provide<T extends Object>(key: ServiceKey<T>, value: T): void;
  inject<T extends Object>(key: ServiceKey<T>): T;
  on<T extends Object>(key: EventKey<T>, handler: (event: T) => void): Disposer;
  emit<T extends Object>(key: EventKey<T>, event: T): Error[];
}

export interface CordisPlugin {
  readonly id: string;
  readonly requires?: string[];
  apply(ctx: PluginContext): void | Promise<void>;
}

export interface PluginInfo {
  id: string;
  generation: number;
  requires: string[];
}

export interface CleanupIssue {
  pluginId: string;
  error: Error;
}

/** restored 只在 reload 失败且旧插件树已按旧定义重建时为 true。 */
export class LifecycleError extends Error {
  readonly issues: CleanupIssue[];
  readonly restored: boolean;
  constructor(message: string, issues: CleanupIssue[], restored: boolean = false) {
    super(message);
    this.name = 'LifecycleError';
    this.issues = issues;
    this.restored = restored;
  }
}
