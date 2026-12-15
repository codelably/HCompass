import { FeatureModule, RouteRegistry } from '@core/module';

@Builder
function __NAME__Page() {
  NavDestination() {
    Text('__NAME__')
  }
}

export class __NAME__Module implements FeatureModule {
  readonly moduleId: string = '__ID__';

  registerRoutes(registry: RouteRegistry): void {
    registry.register('__ID__/main', wrapBuilder(__NAME__Page));
  }
}

export function create__NAME__Module(): __NAME__Module {
  return new __NAME__Module();
}
