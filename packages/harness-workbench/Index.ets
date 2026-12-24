import { FeatureModule, RouteRegistry } from '@core/module';
import { HarnessWorkbench } from './src/main/ets/HarnessWorkbench';
export type { StationProject } from './src/main/ets/ProjectStation';
export { workstationEndpoint } from './src/main/ets/Workstation';
export { HarnessWorkbench } from './src/main/ets/HarnessWorkbench';

@Builder
export function HarnessDestination(): void {
  NavDestination() {
    HarnessWorkbench()
  }.title('智能工作台')
}

export class HarnessWorkbenchModule implements FeatureModule {
  readonly moduleId: string = 'harness-workbench';
  registerRoutes(registry: RouteRegistry): void {
    registry.register('harness/workbench', wrapBuilder(HarnessDestination));
  }
}
