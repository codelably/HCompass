import { UIAbility } from '@kit.AbilityKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { ModuleHost } from '@core/module';
import { IBestInit } from '@ibestservices/ibest-ui-v2';
import { HarnessWorkbenchModule } from '@package/harness-workbench';

export default class EntryAbility extends UIAbility {
  private host: ModuleHost = new ModuleHost();
  private closed: boolean = false;

  onCreate(): void {
    this.host.attach(this.context);
    this.host.bindNavigation(new NavPathStack());
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      const module = this.host.registry;
      if (!module.isBootstrapped()) {
        module.register(new HarnessWorkbenchModule());
        await module.bootstrap();
      }
      if (this.closed) return;
      await stage.loadContent('view/EntryPage');
      stage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      IBestInit(stage, this.context);
    } catch (err) {
      this.host.destroy();
      console.error('Harness window initialization failed ' + (err as Error).message);
    }
  }

  onDestroy(): void {
    this.closed = true;
    this.host.destroy();
  }
}
