/** 功能包的依赖检查、启动和逆序释放。 */
import { Container, CoreServiceKeys, getContainer } from '@core/di';
import { NavigationService } from '@core/navigation';
import { FeatureModule, ModuleContext, RouteRegistry, DefaultRouteRegistry } from './FeatureModule';
import { Logger } from '@core/util';

const TAG: string = 'ModuleRegistry';

export enum ModuleState {
  REGISTERED = 'registered',
  INITIALIZING = 'initializing',
  INITIALIZED = 'initialized',
  FAILED = 'failed'
}

export interface ModuleDiagnostic {
  moduleId: string;
  state: ModuleState;
  phase: string;
  elapsedMs: number;
  error?: string;
}

interface ModuleInfo {
  module: FeatureModule;
  status: ModuleDiagnostic;
}

export interface ModuleRegistryConfig {
  container?: Container;
  routeRegistry?: RouteRegistry;
  enableLog?: boolean;
  strict?: boolean;
}

export class ModuleRegistry {
  private modules: Map<string, ModuleInfo> = new Map();
  private started: ModuleInfo[] = [];
  private container: Container;
  readonly routes: RouteRegistry;
  private enableLog: boolean;
  private strict: boolean;
  private task?: Promise<void>;
  private closed: boolean = false;
  private bootstrapped: boolean = false;

  constructor(config?: ModuleRegistryConfig) {
    this.container = config?.container ?? getContainer();
    this.routes = config?.routeRegistry ?? new DefaultRouteRegistry();
    this.enableLog = config?.enableLog !== false;
    this.strict = config?.strict ?? false;
  }

  register(module: FeatureModule): void {
    if (this.closed || this.task) {
      throw new Error('Module registration closed: ' + module.moduleId);
    }
    if (!module.moduleId.trim()) {
      throw new Error('Empty moduleId');
    }
    if (this.modules.has(module.moduleId)) {
      this.problem('Duplicate module: ' + module.moduleId);
      return;
    }
    const status: ModuleDiagnostic = {
      moduleId: module.moduleId, state: ModuleState.REGISTERED, phase: 'register', elapsedMs: 0
    };
    this.modules.set(module.moduleId, { module, status });
  }

  registerAll(modules: FeatureModule[]): void {
    for (const module of modules) {
      this.register(module);
    }
  }

  // 在调用任何业务代码之前保存任务，重入和并发调用共享同一结果。
  bootstrap(): Promise<void> {
    if (this.closed) {
      return Promise.reject(new Error('ModuleRegistry destroyed'));
    }
    if (!this.task) {
      this.task = Promise.resolve().then(() => this.start());
    }
    return this.task;
  }

  private async start(): Promise<void> {
    try {
      this.checkActive();
      const order: ModuleInfo[] = [];
      const path: string[] = [];
      const visited = new Set<string>();
      for (const info of this.modules.values()) {
        this.visit(info, order, path, visited);
      }
      for (const info of order) {
        this.checkActive();
        await this.initialize(info);
      }
      this.checkActive();
      this.bootstrapped = true;
    } catch (e) {
      this.release();
      throw e instanceof Error ? e : new Error(String(e));
    }
  }

  private visit(info: ModuleInfo, order: ModuleInfo[], path: string[], visited: Set<string>): void {
    const id = info.status.moduleId;
    if (visited.has(id)) {
      return;
    }
    if (path.includes(id)) {
      throw this.failure(info, 'dependencies', 'Circular dependency: ' + path.concat(id).join(' -> '));
    }
    path.push(id);
    for (const dep of info.module.dependencies ?? []) {
      const target = this.modules.get(dep);
      if (target) {
        this.visit(target, order, path, visited);
      } else if (this.strict) {
        throw this.failure(info, 'dependencies', 'Missing dependency: ' + dep);
      } else {
        this.problem(id + ' missing dependency: ' + dep);
      }
    }
    path.pop();
    visited.add(id);
    order.push(info);
  }

  private async initialize(info: ModuleInfo): Promise<void> {
    const module = info.module;
    const status = info.status;
    const begin = Date.now();
    this.started.push(info);
    status.state = ModuleState.INITIALIZING;
    try {
      status.phase = 'registerServices';
      module.registerServices?.(this.container);
      this.checkActive();
      status.phase = 'registerRoutes';
      module.registerRoutes?.(this.routes);
      this.checkActive();
      status.phase = 'registerGuards';
      const navigation = this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService);
      if (module.registerGuards) {
        if (navigation) {
          module.registerGuards(navigation);
        } else {
          this.problem('Missing NavigationService for ' + module.moduleId);
        }
      }
      this.checkActive();
      if (module.onInit) {
        status.phase = 'onInit';
        const context: ModuleContext = {
          container: this.container, routeRegistry: this.routes, navigationService: navigation,
          isActive: (): boolean => !this.closed && this.started.includes(info)
        };
        await module.onInit(context);
        this.checkActive();
      }
      status.phase = 'ready';
      status.state = ModuleState.INITIALIZED;
    } catch (e) {
      throw this.failure(info, status.phase, e instanceof Error ? e.message : String(e));
    } finally {
      status.elapsedMs = Date.now() - begin;
      if (this.enableLog) {
        Logger.info(status.moduleId + ' ' + status.phase + ' ' + status.elapsedMs + 'ms', TAG);
      }
    }
  }

  private checkActive(): void {
    if (this.closed) {
      throw new Error('ModuleRegistry destroyed');
    }
  }

  private problem(message: string): void {
    if (this.strict) {
      throw new Error(message);
    }
    if (this.enableLog) {
      Logger.info(message, TAG);
    }
  }

  private failure(info: ModuleInfo, phase: string, reason: string): Error {
    const status = info.status;
    status.phase = phase;
    status.state = ModuleState.FAILED;
    status.error = reason;
    const error = new Error(status.moduleId + ' [' + phase + '] ' + reason);
    Logger.error(error.message, TAG);
    return error;
  }

  getDiagnostics(): ModuleDiagnostic[] {
    const result: ModuleDiagnostic[] = [];
    for (const info of this.modules.values()) {
      const s = info.status;
      result.push({ moduleId: s.moduleId, state: s.state, phase: s.phase, elapsedMs: s.elapsedMs, error: s.error });
    }
    return result;
  }

  getModuleState(moduleId: string): ModuleState | undefined {
    return this.modules.get(moduleId)?.status.state;
  }

  getModuleIds(): string[] {
    return Array.from(this.modules.keys());
  }

  get size(): number {
    return this.modules.size;
  }

  isBootstrapped(): boolean {
    return this.bootstrapped;
  }

  private release(): void {
    while (this.started.length > 0) {
      const info = this.started.pop();
      try {
        info?.module.onDestroy?.();
      } catch (e) {
        Logger.error('Failed to destroy ' + info?.status.moduleId, TAG);
      }
    }
  }

  destroy(): void {
    this.closed = true;
    this.bootstrapped = false;
    this.release();
    this.modules.clear();
  }
}
