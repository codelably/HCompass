import { AgentHost, Cancellation, Decision, Policy, ReplayProvider, SessionId, Ticket } from '@codelably/harness';

class BoardPolicy implements Policy {
  permitted(ticket: Ticket): boolean {
    return ticket.plugin === 'harness-agent' && ticket.tool === 'team_task_list';
  }

  async review(ticket: Ticket, signal: Cancellation): Promise<Decision> {
    // 此离线示例只读取自己创建的演示数据。真实业务可在这里等待宿主审批。
    return { allow: this.permitted(ticket) && !signal.isCancelled() };
  }
}

export async function runAgentExample(): Promise<string> {
  const provider = new ReplayProvider([
    { text: '', calls: [{ id: 'list', name: 'team_task_list', arguments: '{}' }] },
    { text: '已核对 1 项团队任务', calls: [] }
  ]);
  const host = await AgentHost.open({ provider, policy: new BoardPolicy() });
  const id: SessionId = { account: 'local', workspace: 'example', session: 'board' };
  try {
    const session = host.session(id);
    session.grant(['team'], []);
    const task = session.space.create('核对试用清单');
    session.space.change(task.id, task.revision, 'claim', '复核人');
    host.runtime.setPermissions(id, 'readOnly');
    const turn = host.task(id, 'check');
    const result = await turn.run('读取任务板');
    if (result.status !== 'completed' || !turn.events().some((e) => e.kind === 'tool.finished' && e.text === 'ok')) {
      throw new Error('Board query failed');
    }
    return result.text;
  } finally { await host.close(); }
}
