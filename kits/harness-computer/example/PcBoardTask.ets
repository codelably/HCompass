import { UIContext } from '@kit.ArkUI';
import { PcControl, PcObservation, PcTaskTarget } from '@codelably/harness-computer';

export interface Board {
  context: UIContext;
  revision: () => number;
  // 0 为列表，1 为卡片，2 为紧凑卡片。其他值由用户接管。
  mode: () => number;
  available: () => boolean;
}

function button(board: Board, mode: number, id: string, label: string, after: number): PcControl {
  return {
    id, label, nodeId: 'pc-' + id, action: 'click',
    ready: () => board.available() && board.mode() === mode,
    verify: async (): Promise<boolean> => {
      // 等待应用处理输入后读回状态。正式项目优先等待业务完成通知。
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 300); });
      return board.available() && board.mode() === after;
    }
  };
}

// 每个窗口只创建一次，将返回值传给 HarnessWorkbench 的 pcTarget。
export function boardTask(board: Board): PcTaskTarget {
  return {
    context: board.context, name: '项目看板', revision: board.revision,
    observe: async (goal: string): Promise<PcObservation> => {
      const mode = board.mode();
      if (!board.available() || goal !== '先切换到卡片视图，再开启紧凑布局' || ![0, 1, 2].includes(mode)) {
        return { key: 'unknown', summary: '', complete: false, controls: [] };
      }
      if (mode === 2) return { key: 'compact', summary: '当前为紧凑卡片', complete: true, controls: [] };
      const next = mode === 0 ? button(board, mode, 'card', '卡片', 1) :
        button(board, mode, 'compact', '紧凑布局', 2);
      return {
        key: mode === 0 ? 'list' : 'card',
        summary: mode === 0 ? '当前为列表视图，布局宽松' : '当前为卡片视图，布局宽松',
        complete: false,
        controls: [next, button(board, mode, 'other', '时间线', 3)]
      };
    }
  };
}
