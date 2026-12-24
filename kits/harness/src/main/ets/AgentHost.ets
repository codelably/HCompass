import { Cordis, CordisPlugin } from '@codelably/cordis';
import { Limits, Policy, Provider, SessionId, SessionStore, TurnTask } from './Contracts';
import { Harness, HarnessPlugin } from './Harness';
import { MemoryStore } from './Store';
import { AgentStorage, AgentSpace } from './AgentSpace';
import { AgentPlugin, AgentSession } from './AgentTools';
import { PluginRow } from './Catalog';

export interface AgentOptions {
  provider: Provider;
  policy: Policy;
  events?: SessionStore;
  boards?: AgentStorage;
  limits?: Limits;
  plugins?: CordisPlugin[];
}

/** 独立宿主的生命周期入口。由宿主提供模型、策略、会话标识和存储。 */
export class AgentHost {
  readonly runtime: Harness;
  private cordis: Cordis = new Cordis();
  private agents: AgentPlugin = new AgentPlugin();
  private provider: Provider;
  private store?: AgentStorage;
  private closed: boolean = false;

  private constructor(options: AgentOptions) {
    this.provider = options.provider;
    this.store = options.boards;
    this.runtime = new Harness(options.events ?? new MemoryStore(), this.provider, options.policy, options.limits);
  }

  static async open(options: AgentOptions): Promise<AgentHost> {
    const host = new AgentHost(options);
    try {
      await host.cordis.mount([new HarnessPlugin(() => host.runtime)]);
      await host.cordis.mount([host.agents]);
      if (options.plugins?.length) await host.cordis.mount(options.plugins);
      return host;
    } catch (err) {
      await host.close();
      throw new Error('Cannot start agent');
    }
  }

  session(id: SessionId, catalog: () => PluginRow[] = () => [], changed: () => void = () => {}): AgentSession {
    if (this.closed) throw new Error('Closed');
    const current = this.agents.session(id);
    if (current) return current;
    const session = new AgentSession(new AgentSpace(id, this.provider, this.store, changed), catalog, changed);
    this.agents.attach(id, session);
    return session;
  }

  task(id: SessionId, turn: string): TurnTask {
    this.session(id);
    return this.runtime.task(id, turn);
  }

  suspend(): void { this.agents.suspend(); }
  detach(id: SessionId): void { this.agents.detach(id); }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    await this.cordis.close();
  }
}
