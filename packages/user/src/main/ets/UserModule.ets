/**
 * @file 用户模块
 * @description 实现 FeatureModule 接口，提供模块显式注册
 * @author JunBin.Yang
 */

import { Container } from '@core/di';
import { FeatureModule, RouteRegistry } from '@core/module';
import { IUserInfoRepository, IUserNavSvc,
  UserRoutes,
  USER_INFO_REPOSITORY_KEY, USER_NAV_SVC_KEY } from '@shared/contracts';
import { UserInfoNetworkDataSourceImpl } from './services/datasource/UserInfoNetworkDataSourceImpl';
import { UserInfoRepositoryImpl } from './services/UserInfoRepositoryImpl';
import { profileNavBuilderWrapper } from './navigation/ProfileNav';
import { UserNavSvcImpl } from './services/UserNavSvcImpl';

/**
 * 用户模块
 * 实现 FeatureModule 接口，支持显式注册
 */
export class UserModule implements FeatureModule {
  /**
   * 模块唯一标识
   */
  readonly moduleId: string = 'user';
  readonly dependencies: string[] = ['auth'];

  /**
   * 注册 DI 服务
   * @param container DI 容器
   */
  registerServices(container: Container): void {
    // 注册本模块服务
    container.register<IUserNavSvc>(USER_NAV_SVC_KEY, () => new UserNavSvcImpl(container));
    container.register<IUserInfoRepository>(USER_INFO_REPOSITORY_KEY, () =>
      new UserInfoRepositoryImpl(new UserInfoNetworkDataSourceImpl(container)));
  }

  /**
   * 注册路由
   * @param registry 路由注册器
   */
  registerRoutes(registry: RouteRegistry): void {
    // 注册用户页路由
    registry.register(UserRoutes.Profile, profileNavBuilderWrapper);
  }
}

/**
 * 创建用户模块实例
 */
export function createUserModule(): UserModule {
  return new UserModule();
}
