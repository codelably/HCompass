import { Container } from '@core/di';
import { FeatureModule } from '@core/module';

export class __NAME__Module implements FeatureModule {
  readonly moduleId: string = '__ID__';

  registerServices(container: Container): void {
    container.register<string>('__ID__.title', () => '__NAME__');
  }
}

export function create__NAME__Module(): __NAME__Module {
  return new __NAME__Module();
}
