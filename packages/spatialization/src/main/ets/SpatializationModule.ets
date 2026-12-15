/**
 * @file 沉浸光感演示模块注册
 * @author JunBin.Yang
 */

import { FeatureModule, RouteRegistry } from '@core/module';
import { ImmersiveLightViewBuilder } from './view/ImmersiveLightView';
import { AdaptiveTabViewBuilder } from './view/AdaptiveTabView';

interface SpatializationRouteMap {
  ImmersiveLightView: string;
  AdaptiveTabView: string;
}

export const SPATIALIZATION_ROUTES: SpatializationRouteMap = {
  ImmersiveLightView: 'ImmersiveLightView',
  AdaptiveTabView: 'AdaptiveTabView',
};

export class SpatializationModule implements FeatureModule {
  readonly moduleId: string = 'spatialization';

  registerRoutes(registry: RouteRegistry): void {
    registry.register(SPATIALIZATION_ROUTES.ImmersiveLightView, wrapBuilder(ImmersiveLightViewBuilder));
    registry.register(SPATIALIZATION_ROUTES.AdaptiveTabView, wrapBuilder(AdaptiveTabViewBuilder));
  }
}

export function createSpatializationModule(): SpatializationModule {
  return new SpatializationModule();
}
