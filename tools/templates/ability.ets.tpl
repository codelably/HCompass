import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Container } from '@core/di';
import { FeatureModule, ModuleHost } from '@core/module';
import { hosts } from '../HostStore';

class HomeModule implements FeatureModule {
  readonly moduleId: string = 'home';

  registerServices(container: Container): void {
    container.register<string>('home.title', () => 'HCompass · __ID__');
  }
}

export default class __ABILITY__ extends UIAbility {
  private host: ModuleHost = new ModuleHost();
  private closed: boolean = false;
  private initialized: Promise<boolean> = Promise.resolve(false);

  onCreate(): void {
    hosts.set(this.context, this.host);
    this.host.bindNavigation(new NavPathStack());
    this.initialized = this.start();
  }

  private async start(): Promise<boolean> {
    try {
      const module = this.host.registry;
      module.register(new HomeModule());
      await module.bootstrap();
      return !this.closed;
    } catch (error) {
      this.host.destroy();
      return false;
    }
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    await this.initialized;
    if (!this.closed) {
      await stage.loadContent('view/EntryPage');
    }
  }

  onDestroy(): void {
    this.closed = true;
    hosts.delete(this.context);
    this.host.destroy();
  }
}
