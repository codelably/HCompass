import { Cordis, CordisPlugin, PluginContext } from '@codelably/cordis';
import { Harness, HARNESS, HarnessPlugin, MemoryStore, Provider, Policy, Invocation, ReplayProvider,
  Tool, ToolSpec, SessionId, Ticket, Decision } from '@codelably/harness';

interface TodoInput {
  items: string[];
}

// 生产实现应在同一笔事务中按 operation 去重并保存整批待办。
export interface TodoRepository {
  saveOnce(operation: string, items: string[]): Promise<void>;
}

export class TodoPlugin implements CordisPlugin, Tool {
  readonly id: string = 'meeting-todos';
  readonly requires: string[] = ['harness'];
  readonly version: string = '1.0.0';
  readonly target: string = '本工作区的待办列表';
  readonly spec: ToolSpec = {
    name: 'save_todos',
    description: '将会议中的两条待办同时提交给用户审批，收到拒绝时不要重试。',
    parameters: '{"type":"object","properties":{"items":{"type":"array","items":{"type":"string"},' +
      '"minItems":2,"maxItems":2}},"required":["items"],"additionalProperties":false}'
  };
  private repo: TodoRepository;
  constructor(repo: TodoRepository) { this.repo = repo; }

  apply(ctx: PluginContext): void { ctx.inject(HARNESS).register(ctx, this); }

  prepare(input: string): string {
    const value = JSON.parse(input) as TodoInput;
    if (!value || Object.keys(value).length !== 1 || !Array.isArray(value.items) || value.items.length !== 2) {
      throw new Error('Expected two tasks');
    }
    const items: string[] = [];
    for (const task of value.items) {
      if (typeof task !== 'string' || !task.trim() || task.length > 120 || items.includes(task.trim())) {
        throw new Error('Invalid task');
      }
      items.push(task.trim());
    }
    const normalized: TodoInput = { items };
    return JSON.stringify(normalized);
  }

  async invoke(input: string, context: Invocation): Promise<string> {
    if (context.signal.isCancelled()) throw new Error('Cancelled');
    await this.repo.saveOnce(context.operation, (JSON.parse(input) as TodoInput).items);
    return '用户已确认，已保存两条待办。';
  }
}

class DemoRepository implements TodoRepository {
  saved: Map<string, string[]> = new Map();
  async saveOnce(operation: string, items: string[]): Promise<void> {
    if (!this.saved.has(operation)) this.saved.set(operation, items);
  }
}

// 仅用于离线演示。真实应用应在 review 中展示 ticket 的来源、对象和内容，等待用户操作。
class DemoPolicy implements Policy {
  permitted(ticket: Ticket): boolean { return ticket.tool === 'save_todos'; }
  async review(ticket: Ticket): Promise<Decision> {
    const edited = '{"items":["周五前整理纪要","通知参会人"]}';
    if (ticket.input !== edited) return { allow: false, edit: edited };
    return { allow: true };
  }
}

export async function runMeetingExample(): Promise<string> {
  const provider: Provider = new ReplayProvider([
    { text: '', calls: [{ id: 'call-1', name: 'save_todos',
      arguments: '{"items":["整理纪要","通知参会人"]}' }] },
    { text: '已保存两条待办', calls: [] }
  ]);
  const store = new MemoryStore();
  const repo = new DemoRepository();
  const host = new Cordis();
  const runtime = new Harness(store, provider, new DemoPolicy());
  const id: SessionId = { account: 'demo', workspace: 'team', session: 'meeting' };
  try {
    await host.mount([new TodoPlugin(repo), new HarnessPlugin(() => runtime)]);
    const result = await runtime.submit(id, 'request-1', '整理纪要，通知参会人。');
    if (result.status !== 'completed' || repo.saved.size !== 1) throw new Error('Meeting failed');
    return result.text;
  } finally {
    await host.close();
  }
}
