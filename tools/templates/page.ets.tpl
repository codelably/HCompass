import { common } from '@kit.AbilityKit';
import { CoreServiceKeys } from '@core/di';
import { NavigationService } from '@core/navigation';
import { ModuleHost } from '@core/module';
import { hosts } from '../HostStore';

@Entry
@ComponentV2
struct EntryPage {
  private host?: ModuleHost;
  @Local title: string = '';
  @Local stack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.host = hosts.get(context);
    if (this.host?.registry.isBootstrapped()) {
      this.title = this.host.container.resolve<string>('home.title');
      this.stack = this.host.container.resolve<NavigationService>(CoreServiceKeys.NavigationService)
        .getPathStack() ?? this.stack;
    }
  }

  @Builder
  destination(name: string) {
    if (this.host?.routes.getBuilder(name)) {
      (this.host.routes.getBuilder(name) as WrappedBuilder<[]>).builder()
    }
  }

  build() {
    Navigation(this.stack) {
      Column({ space: 20 }) {
        Text(this.title || '启动失败，请重新打开应用').fontSize(24)
        __BUTTON__
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    }.mode(NavigationMode.Stack).hideTitleBar(true).navDestination(this.destination)
  }
}
