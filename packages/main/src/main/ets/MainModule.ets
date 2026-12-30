/**
 * @file 主页模块
 * @description 实现 FeatureModule 接口，提供模块显式注册
 * @author JunBin.Yang
 */

import { Container } from '@core/di';
import { FeatureModule, RouteRegistry } from '@core/module';
import { MainRoutes, IMainNavSvc, MAIN_NAV_SVC_KEY } from '@shared/contracts';
import { MainNavWrapper } from './navigation/HomeNav';
import { MainNavSvcImpl } from './services/MainNavSvcImpl';

/**
 * 主页模块
 * 实现 FeatureModule 接口，支持显式注册
 */
export class MainModule implements FeatureModule {
  /**
   * 模块唯一标识
   */
  readonly moduleId: string = 'main';

  /**
   * 注册 DI 服务
   * @param container DI 容器
   */
  registerServices(container: Container): void {
    // 注册本模块的导航服务
    container.register<IMainNavSvc>(MAIN_NAV_SVC_KEY, () => new MainNavSvcImpl(container));
  }

  /**
   * 注册路由
   * @param registry 路由注册器
   */
  registerRoutes(registry: RouteRegistry): void {
    // 注册首页路由
    registry.register(MainRoutes.Main, MainNavWrapper);
  }
}

/**
 * 创建主页模块实例
 */
export function createMainModule(): MainModule {
  return new MainModule();
}
