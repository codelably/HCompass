import { CoreServiceKeys, getContainer } from '@core/di';
import { getModuleRegistry, ModuleRegistry } from '@core/module';
import { NAV_PATH_STACK_KEY, NavigationService } from '@core/navigation';
import { NetworkConfig } from "@core/network";
import { MainPage, HdsMainPage } from '@package/main';

/**
 * @file 挂载全局导航栈
 * @description 应用根导航容器，集成新框架导航服务
 * @author Joker.X
 */
@ComponentV2
export struct NavigationHost {
  /**
   * 导航栈
   */
  private registry: ModuleRegistry = getModuleRegistry();
  @Provider(NAV_PATH_STACK_KEY)
  navPathStack: NavPathStack = new NavPathStack();
  @Param isHds: boolean = false;
  @Local ready: boolean = false;
  @Local failed: boolean = false;
  private visibleHost: boolean = false;

  aboutToAppear(): void {
    this.visibleHost = true;
    const container = getContainer();
    const existing = container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService);
    if (existing) {
      this.navPathStack = existing.getPathStack() ?? this.navPathStack;
    } else {
      const config = container.tryResolve<NetworkConfig>(CoreServiceKeys.ConfigManager);
      const navigation = new NavigationService(this.navPathStack, config?.enableLog ?? false);
      container.register<NavigationService>(CoreServiceKeys.NavigationService, () => navigation);
    }
    this.registry.bootstrap().then(() => {
      if (this.visibleHost && this.registry.isBootstrapped()) {
        this.ready = true;
      }
    }).catch(() => {
      if (this.visibleHost) {
        this.failed = true;
      }
    });
  }

  aboutToDisappear(): void {
    this.visibleHost = false;
  }

  /**
   * 导航目标构建器
   * @param name 路由名称
   * @returns 路由构建器
   */
  @Builder
  PagesMap(name: string) {
    if (this.registry.routes.getBuilder(name) !== undefined) {
      (this.registry.routes.getBuilder(name) as WrappedBuilder<[]>).builder();
    }
  }

  /**
   * 导航目标构建器
   * @returns 路由构建器
   */
  build() {
    Navigation(this.navPathStack) {
      if (this.failed) {
        Text('启动失败，请重新打开应用')
      } else if (!this.ready) {
        LoadingProgress().width(32).height(32)
      } else if (this.isHds) {
        HdsMainPage()
      } else {
        MainPage()
      }
    }
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.PagesMap)
  }
}
