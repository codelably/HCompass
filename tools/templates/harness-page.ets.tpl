import { common } from '@kit.AbilityKit';
import { CoreServiceKeys } from '@core/di';
import { ModuleHost } from '@core/module';
import { NavigationService } from '@core/navigation';
import { HarnessWorkbench } from '@package/harness-workbench';
import { hosts } from '../HostStore';

@Entry
@ComponentV2
struct EntryPage {
  @Local private active: boolean = true;
  @Local private stack: NavPathStack = new NavPathStack();
  private host?: ModuleHost;
  private back: () => boolean = () => false;
  private bindBack: (handler: () => boolean) => void = (handler: () => boolean) => { this.back = handler; };
  onBackPress(): boolean { return this.stack.size() === 0 && this.back(); }
  aboutToAppear(): void {
    this.host = hosts.get(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.stack = this.host?.container.resolve<NavigationService>(CoreServiceKeys.NavigationService)
      .getPathStack() ?? this.stack;
  }
  onPageShow(): void { this.active = true; }
  onPageHide(): void { this.active = false; }

  @Builder
  destination(name: string) {
    if (this.host?.routes.getBuilder(name)) {
      (this.host.routes.getBuilder(name) as WrappedBuilder<[]>).builder()
    }
  }

  build() {
    Navigation(this.stack) {
      HarnessWorkbench({ visiblePage: this.active, learnExample: true, bindBack: this.bindBack })
    }.mode(NavigationMode.Stack).hideTitleBar(true).navDestination(this.destination)
  }
}
