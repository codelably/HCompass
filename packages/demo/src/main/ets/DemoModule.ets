/**
 * @file 示例模块
 * @description 实现 FeatureModule 接口，提供框架功能演示
 * @author JunBin.Yang
 */

import { Container } from '@core/di';
import { FeatureModule, RouteRegistry } from '@core/module';
import { ACCOUNT_STORE_REPOSITORY_KEY, DEMO_NAV_SVC_KEY,
  IAccountStoreRepository,
  IDemoNavSvc } from '@shared/contracts';
import { GoodsNetworkDataSourceImpl } from './services/datasource/GoodsNetworkDataSourceImpl';
import { GoodsRepositoryImpl } from './services/GoodsRepositoryImpl';
import { GOODS_REPOSITORY_KEY, IGoodsRepository } from './services/IGoodsRepository';
import { RouteGraph } from './navigation/RouteGraph';
import { AccountStoreRepositoryImpl } from './services/AccountStoreRepositoryImpl';
import { DemoNavSvcImpl } from './services/DemoNavSvcImpl';

/**
 * 示例模块
 * 实现 FeatureModule 接口，支持显式注册
 */
export class DemoModule implements FeatureModule {
  /**
   * 模块唯一标识
   */
  readonly moduleId: string = 'demo';

  /**
   * 注册 DI 服务
   * @param container DI 容器
   */
  registerServices(container: Container): void {
    // 注册本模块服务
    container.register<IGoodsRepository>(GOODS_REPOSITORY_KEY, () =>
      new GoodsRepositoryImpl(new GoodsNetworkDataSourceImpl(container)));
    container.register<IDemoNavSvc>(DEMO_NAV_SVC_KEY, () => new DemoNavSvcImpl(container));
    container.register<IAccountStoreRepository>(ACCOUNT_STORE_REPOSITORY_KEY, () => new AccountStoreRepositoryImpl());
  }

  /**
   * 注册路由
   * @param registry 路由注册器
   */
  registerRoutes(registry: RouteRegistry): void {
    RouteGraph.register(registry);
  }
}

/**
 * 创建示例模块实例
 */
export function createDemoModule(): DemoModule {
  return new DemoModule();
}
