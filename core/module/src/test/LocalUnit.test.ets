import { describe, it, expect } from '@ohos/hypium';
import { ModuleHost } from '../main/ets/ModuleHost';
import { FeatureModule } from '../main/ets/FeatureModule';

class TestFeature implements FeatureModule {
  readonly moduleId: string;
  readonly dependencies: string[];
  private events: string[];

  constructor(id: string, events: string[], dependencies: string[] = []) {
    this.moduleId = id;
    this.events = events;
    this.dependencies = dependencies;
  }

  onInit(): void {
    this.events.push(this.moduleId);
  }

  onDestroy(): void {
    this.events.push('-' + this.moduleId);
  }
}

export default function localUnitTest() {
  describe('ModuleRegistry', () => {
    it('dependencyOrderAndCleanup', 0, async () => {
      const events: string[] = [];
      const host = new ModuleHost();
      host.registry.registerAll([new TestFeature('user', events, ['auth']), new TestFeature('auth', events)]);
      const started = host.registry.bootstrap();
      expect(host.registry.bootstrap() === started).assertTrue();
      await started;
      expect(host.registry.isBootstrapped()).assertTrue();
      host.destroy();
      host.destroy();
      expect(events.join(',')).assertEqual('auth,user,-user,-auth');
    });

    it('rejectMissingDependency', 0, async () => {
      const host = new ModuleHost();
      host.registry.register(new TestFeature('user', [], ['auth']));
      let rejected = false;
      try {
        await host.registry.bootstrap();
      } catch (error) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      expect(host.registry.getDiagnostics()[0].phase).assertEqual('dependencies');
      host.destroy();
    });
  });
}
