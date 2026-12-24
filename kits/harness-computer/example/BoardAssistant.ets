import { ActionProposal, ActionResult, ComputerSession, Disclosure, Observation, Surface,
  captureComponent } from '@codelably/harness-computer';
import { LLM } from '@codelably/harness-llm';
import { UIContext } from '@kit.ArkUI';

/** 宿主只开放视图切换。前台变化、人工接管、数据或布局变化时递增版本。 */
export interface BoardHost {
  context: UIContext;
  revision: () => number;
  active: () => boolean;
  current: () => string;
  select: (view: string) => void;
  preview: (request: Disclosure) => Promise<boolean>;
  approve: (action: ActionProposal) => Promise<boolean>;
}

export class BoardAssistant {
  private session?: ComputerSession;

  /** 从 onPageHide、返回、停止及人工接管入口调用。 */
  stop(): void {
    this.session?.stop();
    this.session = undefined;
  }

  async run(host: BoardHost, model: LLM, goal: string, includeImage: boolean): Promise<ActionResult> {
    this.stop();
    const surface: Surface = {
      observe: async (): Promise<Observation | undefined> => {
        if (!host.active()) return undefined;
        const revision = host.revision();
        // 只给三个按钮所在的容器加 .id('board-views')，审批栏在容器外预留固定高度。
        const image = includeImage ? (await captureComponent(host.context, 'board-views')).data : undefined;
        if (!host.active() || revision !== host.revision()) return undefined;
        return { target: '项目看板', revision: revision.toString(), image,
          controls: [{ id: 'list', label: '列表' }, { id: 'card', label: '卡片' }, { id: 'calendar', label: '日历' }] };
      },
      activate: (target: string, version: string, id: string): boolean => {
        if (!host.active() || target !== '项目看板' || host.revision().toString() !== version ||
          !['list', 'card', 'calendar'].includes(id)) return false;
        host.select(id);
        return true;
      },
      verify: async (target: string, id: string): Promise<boolean> => host.active() && host.current() === id
    };
    const session = new ComputerSession(model, surface);
    this.session = session;
    try {
      const proposal = await session.propose(goal, request => host.preview(request));
      if (!proposal) return 'denied';
      return await session.execute(action => host.approve(action));
    } finally {
      session.stop();
      if (this.session === session) this.session = undefined;
    }
  }
}
