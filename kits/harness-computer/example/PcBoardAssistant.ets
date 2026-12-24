import { UIContext } from '@kit.ArkUI';
import { LLM } from '@codelably/harness-llm';
import { ActionProposal, ActionResult, Disclosure, PcControl, PcInputSession } from '@codelably/harness-computer';

export interface PcBoard {
  context: UIContext;
  /** 数据、控件绑定、布局或选择发生变化时递增。 */
  revision: () => number;
  /** 只在目标按钮可用、无遮挡、无弹层且不会触发敏感操作时返回 true。 */
  available: (view: string) => boolean;
  selected: () => string;
  preview: (request: Disclosure) => Promise<boolean>;
  /** 展示目标和操作，由用户点击申请系统输入授权。 */
  requestInput: (proposal: ActionProposal) => Promise<boolean>;
  /** 系统授权完成后显示独立的确认按钮，不能复用上一条同意。 */
  confirm: (proposal: ActionProposal) => Promise<boolean>;
}

/** 在自有看板按钮上分别设置 .id('board-list') 与 .id('board-card')。
 * 预览与确认区预留固定高度，不覆盖、不移动目标按钮。 */
export class PcBoardAssistant {
  private pending?: PcInputSession;

  stop(): void {
    this.pending?.stop();
    this.pending = undefined;
  }

  private button(host: PcBoard, view: string, label: string): PcControl {
    return {
      id: view, label, nodeId: 'board-' + view, action: 'click',
      ready: () => host.available(view) && host.selected() !== view,
      verify: async (): Promise<boolean> => {
        // 等待派发产生的真实变化，不重发点击。
        for (let i = 0; i < 10; i++) {
          if (host.selected() === view) return true;
          await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 50); });
        }
        return host.selected() === view;
      }
    };
  }

  /** 离开页面、宿主接管或用户停止时调用 stop() 并关闭宿主的确认 UI。 */
  async run(host: PcBoard, model: LLM, goal: string): Promise<ActionResult> {
    this.stop();
    const controls = [this.button(host, 'list', '列表'), this.button(host, 'card', '卡片')]
      .filter((control: PcControl) => control.ready());
    if (!controls.length) return 'stale';
    const step = new PcInputSession(model, { context: host.context, name: '项目看板',
      revision: () => host.revision(), controls });
    this.pending = step;
    try {
      const proposal = await step.propose(goal, (request: Disclosure) => host.preview(request));
      if (!proposal || !await host.requestInput(proposal)) return 'denied';
      const permission = await step.authorize();
      if (permission !== 'ready') return permission === 'denied' ? 'denied' : 'stale';
      return await step.execute((action: ActionProposal) => host.confirm(action));
    } finally {
      step.stop();
      if (this.pending === step) this.pending = undefined;
    }
  }
}
