import { Cancellation, ModelReply, ModelRequest, Provider } from './Contracts';
import { Bundle } from './Catalog';

interface Items { items: string[]; }

/** 已验证工作流只构造工具提议。真实调用仍走 TurnRunner 的权限检查与日志。 */
export class BundleRun implements Provider {
  private items: string[];
  constructor(bundle: Bundle, input: string) {
    const lines = input.split(/[；;。\r\n]/).map((s: string) => s.trim()).filter((s: string) => s.length > 0);
    this.items = bundle.steps.includes('unique') ? Array.from(new Set(lines)) : lines;
    if (!this.items.length || this.items.length > 6 || this.items.some((s: string) => s.length > 120)) {
      throw new Error('Invalid workflow input');
    }
  }

  async stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    const last = request.messages[request.messages.length - 1];
    if (signal.isCancelled() || !request.tools.some((spec) => spec.name === 'save_todos')) {
      throw new Error('Unavailable tool');
    }
    if (last.role === 'tool') {
      const text = last.content === 'denied' ? '已取消，本次没有保存。' : '已保存确认后的待办。';
      delta(text);
      return { text, calls: [] };
    }
    const batch: Items = { items: this.items };
    return { text: '', calls: [{ name: 'save_todos', id: 'workflow', arguments: JSON.stringify(batch) }] };
  }
}
