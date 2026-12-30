/**
 * @file 导航服务实现
 * @description 本模块的导航服务
 * @author JunBin.Yang
 */

import { IAuthNavSvc, AuthRoutes } from '@shared/contracts';
import { Container, CoreServiceKeys } from '@core/di';
import { NavigationService } from '@core/navigation';

export class AuthNavSvcImpl implements IAuthNavSvc {
  private readonly container: Container;

  constructor(container: Container) {
    this.container = container;
  }

  toLogin(): void {
    const navigation = this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService);
    navigation?.navigateTo(AuthRoutes.Login);
  }
  toSmsLogin(): void {}
}