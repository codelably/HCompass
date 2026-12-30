import { ServiceContainer, CoreServiceKeys } from '@core/di';
import { NavigationService } from '@core/navigation';
import { RouteRegistry } from './FeatureModule';
import { ModuleRegistry, ModuleCleanupIssue } from './ModuleRegistry';

/** 每个入口单独持有一份路由表。 */
export class ScopedRouteRegistry implements RouteRegistry {
  private builders: Map<string, WrappedBuilder<[]>> = new Map();
  private strict: boolean;
  private disposed: boolean = false;

  constructor(strict: boolean = true) {
    this.strict = strict;
  }

  register(name: string, builder: WrappedBuilder<[]>): void {
    if (this.disposed) {
      throw new Error('Route registry disposed');
    }
    if (this.strict && this.builders.has(name)) {
      throw new Error('Duplicate route: ' + name);
    }
    this.builders.set(name, builder);
  }

  getBuilder(name: string): WrappedBuilder<[]> | undefined {
    return this.builders.get(name);
  }

  clear(): void {
    this.builders.clear();
  }

  dispose(): void {
    this.disposed = true;
    this.clear();
  }
}

/** 入口或窗口独占的业务资源。无导航的宿主可直接启动 registry。 */
export class ModuleHost {
  readonly container: ServiceContainer;
  readonly routes: ScopedRouteRegistry;
  readonly registry: ModuleRegistry;
  private static readonly hosts: WeakMap<Object, ModuleHost> = new WeakMap();
  private owner?: Object;
  private navigation?: NavigationService;
  private closed: boolean = false;

  constructor(strict: boolean = true) {
    this.container = new ServiceContainer(undefined, strict);
    this.routes = new ScopedRouteRegistry(strict);
    this.registry = new ModuleRegistry({
      container: this.container, routeRegistry: this.routes, strict,
      onRelease: () => this.release()
    });
  }

  /** 以入口上下文或独立窗口对象为键，禁止另一个活跃宿主覆盖该键。 */
  attach(owner: Object): void {
    if (this.closed) throw new Error('ModuleHost destroyed');
    const existing = ModuleHost.hosts.get(owner);
    if ((existing && existing !== this) || (this.owner && this.owner !== owner)) {
      throw new Error('ModuleHost already attached');
    }
    this.owner = owner;
    ModuleHost.hosts.set(owner, this);
  }

  static find(owner?: Object): ModuleHost | undefined {
    return owner ? ModuleHost.hosts.get(owner) : undefined;
  }

  static requireHost(owner?: Object): ModuleHost {
    const host = ModuleHost.find(owner);
    if (!host) throw new Error('No ModuleHost for this context');
    return host;
  }

  bindNavigation(stack: NavPathStack, enableLog: boolean = false): NavigationService {
    if (this.closed) {
      throw new Error('ModuleHost destroyed');
    }
    const navigation = new NavigationService(stack, enableLog);
    this.container.register<NavigationService>(CoreServiceKeys.NavigationService, () => navigation);
    this.navigation = navigation;
    return navigation;
  }

  private release(): void {
    this.closed = true;
    if (this.owner && ModuleHost.hosts.get(this.owner) === this) {
      ModuleHost.hosts.delete(this.owner);
    }
    this.owner = undefined;
    try {
      if (this.navigation) {
        this.navigation.dispose();
      } else {
        this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService)?.clearGuards();
      }
      this.navigation = undefined;
    } finally {
      this.routes.dispose();
      this.container.dispose();
    }
  }

  close(): Promise<ModuleCleanupIssue[]> {
    return this.registry.close();
  }

  destroy(): void {
    this.registry.destroy();
  }
}
