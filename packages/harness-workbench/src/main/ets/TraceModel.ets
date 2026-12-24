import type { Fact } from '@codelably/harness';

export interface TracePoint {
  seq: number;
  label: string;
  detail: string;
  offset: number;
  failed: boolean;
}

export interface TraceTurn {
  key: string;
  first: number;
  title: string;
  status: string;
  start: number;
  duration: number;
  tokens: number;
  reports: number;
  tools: number;
  points: TracePoint[];
}

export function recoveryText(kind: string, detail: string): string {
  if (kind === 'model.recovered') return '模型请求已恢复';
  if (kind === 'model.context_limit') return detail === 'image' ? '上下文超限，未重发图片' : '上下文超限，请缩短输入或减少引用';
  if (!/^\d{1,10}(\/\d{1,10}){0,2}$/.test(detail)) return '';
  if (kind === 'model.retry') {
    const fields = detail.split('/');
    return 'HTTP ' + fields[0] + ' · ' + elapsed(Number(fields[2])) + ' 后第 ' + fields[1] + ' 次重试';
  }
  if (kind === 'model.retrying') return '正在进行第 ' + detail + ' 次重试';
  if (kind === 'model.rejected') return '模型拒绝了本次请求 · HTTP ' + detail + '，未自动重试';
  if (kind === 'model.exhausted') return '重试次数已用完 · HTTP ' + detail;
  if (kind === 'history.reduced') {
    const counts = detail.split('/');
    return '本轮临时省略 ' + counts[0] + ' 轮历史' +
      (counts.length === 3 ? ' · 历史估算 ' + counts[1] + ' → ' + counts[2] + ' Token' : '');
  }
  if (kind === 'tool.cycle') return '工具调用循环未取得进展，已停止 · ' + detail;
  if (kind === 'tool.repeat') return '同一工具连续 ' + detail + ' 次返回相同结果，已提醒模型调整方法';
  if (kind === 'tool.timeout') return '工具执行超过 ' + elapsed(Number(detail)) + '，已停止等待';
  return '';
}

export function elapsed(ms: number): string {
  if (ms < 0) return '耗时未知';
  return ms < 1000 ? ms + ' ms' : (ms / 1000).toFixed(1) + ' s';
}

export const agentLabels: Record<string, string> = {
  'job_start': '启动后台任务', 'job_list': '查看后台任务', 'job_output': '读取任务输出', 'job_kill': '停止后台任务',
  'team_task_create': '新建团队任务', 'team_task_get': '查看任务详情', 'team_task_list': '查看任务板',
  'team_task_update': '更新任务板', 'team_task_run': '委派团队任务', 'skill_list': '查找技能', 'skill': '加载技能',
  'connector_list': '查询服务', 'connector_call': '调用服务', 'web_search': '搜索网页', 'web_fetch': '读取网页'
};

const displayTools: string[] = Object.keys(agentLabels).concat(['save_todos', 'plan_steps', 'mcp_call', 'lsp', 'ask_user', 'delegate_task',
  'delegate_tasks', 'list_files', 'read_file', 'search_files', 'create_file', 'edit_file', 'apply_patch', 'run_command']);

// 只投影可公开的事件元数据，不将内部操作 ID、工具参数、提示词或摘要依据传给界面。
export function traceTurns(events: Fact[]): TraceTurn[] {
  const groups = new Map<string, TraceTurn>();
  const turns: TraceTurn[] = [];
  for (const event of events) {
    const stamp = event.occurredAt ?? -1;
    const key = event.turn || 'history/' + event.seq;
    let row = groups.get(key);
    if (!row) {
      row = { key, first: event.seq, title: event.turn ? '会话轮次' : '历史管理', start: stamp, tokens: 0, reports: 0,
        duration: -1, tools: 0, status: event.turn ? '未结束' : '已记录', points: [] };
      turns.push(row);
      groups.set(key, row);
    }
    const point: TracePoint = { seq: event.seq, label: '', detail: '', failed: false,
      offset: row.start > 0 && stamp >= row.start ? stamp - row.start : -1 };
    switch (event.kind) {
      case 'user.accepted':
        point.label = '接收输入';
        point.detail = event.text.length + ' 字符';
        break;
      case 'model.usage':
        point.label = '模型用量';
        if (/^\d{1,12}$/.test(event.text)) {
          point.label = '模型用量 · 第 ' + (++row.reports) + ' 次上报';
          row.tokens += Number(event.text);
          point.detail = event.text + ' Token';
        }
        break;
      case 'tool.requested':
      case 'tool.started':
        if (event.kind === 'tool.requested') row.tools++;
        point.label = event.kind === 'tool.started' ? '执行工具' : '请求工具';
        point.detail = displayTools.includes(event.text) ? event.text : '外部工具';
        break;
      case 'approval.resolved':
        point.label = '审批';
        point.detail = event.text === 'session' ? '本会话已授权读取' : event.text === 'approved' ? '已允许' : event.text === 'edited' ? '已修改' : '已拒绝';
        break;
      case 'tool.finished':
        point.label = '工具结束';
        point.detail = event.text === 'ok' ? '成功' : event.text === 'read_failed' ? '读取未完成' : '未执行';
        break;
      case 'tool.reconciled':
        point.label = '核对执行结果';
        point.detail = event.text === 'applied' ? '已执行' : '未执行';
        break;
      case 'assistant.completed':
        point.label = '收到回复';
        point.detail = event.text.length + ' 字符';
        break;
      case 'turn.closed':
        row.duration = point.offset;
        row.status = event.text === 'completed' ? '已完成' : event.text === 'cancelled' ? '已停止' : '未完成';
        point.label = '本轮结束';
        point.detail = row.status;
        point.failed = row.status === '未完成';
        break;
      case 'history.compacted': point.label = '精简历史'; break;
      case 'history.progress': point.label = '处理分段'; break;
      case 'history.summary': point.label = '生成摘要'; break;
      case 'history.restored': point.label = '恢复版本'; break;
      case 'history.revised': point.label = '修订摘要'; break;
      default:
        point.detail = recoveryText(event.kind, event.text);
        if (!point.detail) continue;
        point.failed = ['model.context_limit', 'model.exhausted', 'model.rejected', 'tool.timeout', 'tool.cycle'].includes(event.kind);
        point.label = event.kind === 'history.reduced' ? '上下文恢复' :
          event.kind.startsWith('tool.') ? '工具保护' : '请求恢复';
        break;
    }
    row.points.push(point);
  }
  return turns.filter((item: TraceTurn) => item.points.length > 0).reverse();
}
