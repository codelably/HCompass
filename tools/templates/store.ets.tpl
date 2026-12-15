import { common } from '@kit.AbilityKit';
import { ModuleHost } from '@core/module';

export const hosts: WeakMap<common.UIAbilityContext, ModuleHost> = new WeakMap();
