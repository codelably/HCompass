import { ServiceContainer, CoreServiceKeys } from '@core/di';
import { NavigationService } from '@core/navigation';
import { RouteRegistry } from './FeatureModule';
import { ModuleRegistry } from './ModuleRegistry';

/** 每个入口单独持有一份路由表。 */
export class ScopedRouteRegistry implements RouteRegistry {
  private builders: Map<string, WrappedBuilder<[]>> = new Map();
  private strict: boolean;

  constructor(strict: boolean = true) {
    this.strict = strict;
  }

  register(name: string, builder: WrappedBuilder<[]>): void {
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
}

/** 入口或窗口独占的业务资源。无导航的宿主可直接启动 registry。 */
export class ModuleHost {
  readonly container: ServiceContainer;
  readonly routes: ScopedRouteRegistry;
  readonly registry: ModuleRegistry;
  private closed: boolean = false;

  constructor(strict: boolean = true) {
    this.container = new ServiceContainer(undefined, strict);
    this.routes = new ScopedRouteRegistry(strict);
    this.registry = new ModuleRegistry({ container: this.container, routeRegistry: this.routes, strict: strict });
  }

  bindNavigation(stack: NavPathStack, enableLog: boolean = false): NavigationService {
    if (this.closed) {
      throw new Error('ModuleHost destroyed');
    }
    const navigation = new NavigationService(stack, enableLog);
    this.container.register<NavigationService>(CoreServiceKeys.NavigationService, () => navigation);
    return navigation;
  }

  destroy(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    try {
      this.registry.destroy();
      this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService)?.clearGuards();
    } finally {
      this.routes.clear();
      this.container.clear();
    }
  }
}
