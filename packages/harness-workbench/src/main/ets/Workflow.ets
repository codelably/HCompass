import { demoGroupReply } from './LineRepair';
import { HttpStatusError } from '@codelably/harness-llm';
import { demoPatch } from './Project';
import { Cancellation, Decision, Fact, Invocation, ModelReply, ModelRequest, Policy, Provider, Ticket,
  Tool, ToolSpec, HARNESS } from '@codelably/harness';
import { CordisPlugin, PluginContext } from '@codelably/cordis';

export interface Batch {
  items: string[];
}

export function normalize(input: string): string {
  const value = JSON.parse(input) as Batch;
  if (!value || Object.keys(value).length !== 1 || !Array.isArray(value.items) ||
    value.items.length < 1 || value.items.length > 6) throw new Error('Invalid tasks');
  const items: string[] = [];
  for (const text of value.items) {
    if (typeof text !== 'string' || !text.trim() || text.length > 120 ||
      /[\r\n]/.test(text) || items.includes(text.trim())) throw new Error('Invalid item');
    items.push(text.trim());
  }
  const batch: Batch = { items };
  return JSON.stringify(batch);
}

export class WorkspaceTool implements CordisPlugin, Tool {
  readonly id: string = 'meeting-notes';
  readonly requires: string[] = ['harness'];
  readonly version: string = '1.0.0';
  readonly target: string = '当前会话的本地待办';
  readonly spec: ToolSpec = {
    name: 'save_todos',
    description: '仅在用户要求提取或保存待办时，将一到六条待办合并为一次审批。用户拒绝时不要重试。',
    parameters: '{"type":"object","properties":{"items":{"type":"array","items":{"type":"string"},' +
      '"minItems":1,"maxItems":6}},"required":["items"],"additionalProperties":false}'
  };
  private save: (operation: string, input: string) => void;
  constructor(save: (operation: string, input: string) => void) { this.save = save; }
  apply(ctx: PluginContext): void { ctx.inject(HARNESS).register(ctx, this); }
  prepare(input: string): string { return normalize(input); }
  async invoke(input: string, context: Invocation): Promise<string> {
    if (context.signal.isCancelled()) throw new Error('Cancelled');
    this.save(context.operation, input);
    return '已在本地保存经用户确认的待办';
  }
}

export type ReviewHandler = (token: string, items: string[], source: string) => void;

/** 仅持有一次性批准，切走、超时、卸载或替换请求时作废。 */
export class ApprovalGate implements Policy {
  private show: ReviewHandler;
  private serial: number = 0;
  private token: string = '';
  private finish?: (decision: Decision) => void;
  private expires: number = 0;
  private input: string = '';
  private enabled: () => boolean;
  constructor(show: ReviewHandler, enabled: () => boolean) {
    this.show = show;
    this.enabled = enabled;
  }

  permitted(ticket: Ticket): boolean {
    return this.enabled() && ticket.tool === 'save_todos' && ticket.plugin === 'meeting-notes';
  }

  invalidate(): void {
    this.finish?.({ allow: false });
  }

  respond(token: string, allow: boolean, items: string[]): void {
    if (!token || token !== this.token) return;
    if (!allow || Date.now() >= this.expires || !this.enabled()) {
      this.invalidate();
      return;
    }
    const batch: Batch = { items };
    const normalized = normalize(JSON.stringify(batch));
    if (normalized === this.input) this.finish?.({ allow: true });
    else this.finish?.({ allow: false, edit: normalized });
  }

  async review(ticket: Ticket, signal: Cancellation): Promise<Decision> {
    this.invalidate();
    if (!this.permitted(ticket) || signal.isCancelled()) return { allow: false };
    this.expires = ticket.expiresAt;
    this.input = ticket.input;
    const token = (++this.serial).toString() + '-' + ticket.turn;
    this.token = token;
    return new Promise<Decision>((resolve) => {
      const timer = setTimeout(() => this.invalidate(), Math.max(0, ticket.expiresAt - Date.now()));
      let off: () => void = () => {};
      this.finish = (choice: Decision) => {
        if (token !== this.token) return;
        clearTimeout(timer);
        off();
        this.token = '';
        this.finish = undefined;
        this.show('', [], '');
        resolve(choice);
      };
      off = signal.onCancel(() => this.invalidate());
      if (token === this.token) {
        this.show(token, (JSON.parse(ticket.input) as Batch).items,
          '会议助手 · ' + ticket.target + ' · 60 秒内有效');
      }
    });
  }
}

export function statusText(status: string): string {
  if (status === 'stalled') return '工具交替调用但结果未变化，已停止。请核对现有结果并调整任务。';
  if (status === 'tool_timeout') return '工具已超时。请先核对执行结果，避免重复操作。';
  if (status === 'timeout') return '请求超时，请检查网络后重试。';
  if (status === 'budget') return '已达到本轮调用上限。';
  if (status === 'cancelled') return '已停止。';
  if (status === 'interrupted') return '上次任务已中断，未自动重试。';
  return '本轮未完成，请检查模型连接或输入内容。';
}

export function toolText(e: Fact): string {
  if (e.kind === 'approval.resolved' && e.text === 'denied') return '已拒绝保存';
  if (e.kind === 'approval.resolved' && e.text === 'edited') return '已修改，等待再次确认';
  if (e.kind === 'tool.finished') return e.text === 'ok' ? '待办已保存到本机' : '已跳过写入';
  if (e.kind === 'tool.reconciled') return e.text === 'applied' ? '已核对本地写入' : '已核对，未写入';
  if (e.kind === 'tool.requested') return '会议助手提出保存待办';
  return '';
}

/** 无网络的确定性示例，不把规则处理伪装成模型推理。 */
interface BatchFile { name: string; text?: string; }
interface DemoPoint { file_path: string; line: number; character: number; code: number; }
interface DemoReport { items: DemoPoint[]; total: number; }

function demoAnalysis(raw: string): string {
  try {
    const report = JSON.parse(raw) as DemoReport;
    if (report.total === 0) return '授权范围内没有发现类型错误。';
    const row = report.items[0];
    const tip = row.code === 2322 ? '核对赋值两侧的类型，再根据定义修订声明。' : '请在工作站定位并核对定义。';
    return '发现 ' + report.total + ' 个错误。首个错误位于 ' + row.file_path + ' 第 ' + row.line + ' 行第 ' +
      row.character + ' 列（TS' + row.code + '）。' + tip + '未修改文件。';
  } catch (err) { return '未获得诊断结果，请检查工作站和授权。'; }
}

export class LocalDemo implements Provider {
  private attempts: number = 0;

  forTurn(): Provider { return new LocalDemo(); }

  async stream(req: ModelRequest, delta: (value: string) => void, signal: Cancellation): Promise<ModelReply> {
    const last = req.messages[req.messages.length - 1];
    // 演示助手按输入分行，不能把附带的项目约定当成待办或调用指令。
    const raw = last.content.split('\n\n【项目指令 · ')[0].trim();
    if (last.role === 'user' && !req.tools.length && raw.startsWith('【联合修复】')) {
      return { text: demoGroupReply(raw), calls: [] };
    }
    if (last.role === 'user' && !req.tools.length && raw.startsWith('【断言修复】')) {
      const sum = (raw.includes('"assertion":"expect(total(2, 3)).assertEqual(5)"') ||
        (raw.includes('sumPair(2, 3)') && raw.includes('expect(actual).assertEqual(5)'))) &&
        raw.includes('"current":"  return a - b;"');
      return { text: sum ? '{"replacement":"  return a + b;","reason":"求和示例中 2 + 3 应为 5，将减法改为加法。"}' : '{}', calls: [] };
    }
    if (last.role === 'user' && !req.tools.length && raw.startsWith('【单行修复】')) {
      const sample = raw.includes('"code":2322') && raw.includes('"current":"export const version: number = release;"');
      return { text: sample ?
        '{"replacement":"export const version: string = release;","reason":"示例中的 release 是字符串，保留版本号并修正接收类型。"}' :
        '{}', calls: [] };
    }
    if (last.role === 'user' && raw === '演示请求恢复') {
      if (this.attempts++ === 0) throw new HttpStatusError(503);
      return { text: '**重试成功**\n\n本地模拟的首次请求返回了 HTTP 503，第二次请求成功。打开「轨迹」可以查看等待时间。', calls: [] };
    }
    if (last.role === 'user' && raw === '演示上下文超限') {
      if (req.messages.length > 1 && this.attempts++ === 0) throw new HttpStatusError(400, true);
      return { text: this.attempts ? '已使用缩短的历史完成本轮。原会话记录仍在本机。' :
        '请先完成一轮对话，再在同一会话中演示。', calls: [] };
    }
    let text = '';
    if (!req.tools.length && (raw.startsWith('【分段摘要】') || raw.startsWith('【合并摘要】'))) {
      const merge = raw.startsWith('【合并摘要】');
      const body = raw.slice(raw.indexOf('\n\n') + 2);
      const items = body.split('\n').map((line: string) => line.trim()).filter((line: string) =>
        !!line && !/^(上版摘要 · )?(用户|助手) #\d+$|^第 \d+ 段$|^本地摘录|^分段整理会话/.test(line));
      const unique = Array.from(new Set(items));
      const excerpt = unique.slice(0, 12).join('\n').slice(0, 1100).replace(/[\uD800-\uDBFF]$/, '');
      return { text: (merge ? '本地摘录 · 合并\n' : '本地摘录\n') + excerpt, calls: [] };
    }
    if (last.role === 'user' && raw.includes('\n\n【引用资料】')) {
      const sources = raw.split('\n').filter((line: string) => /^\[资料[1-4]\] /.test(line));
      return { text: '本地演示已收到 ' + sources.length + ' 条引用，未联网。\n\n' + sources.join('\n\n'), calls: [] };
    }
    if (raw.startsWith('【会审追问】')) {
      return { text: '补充意见：发布前记录上一版包的摘要，安装回退后核对数据迁移结果。', calls: [] };
    }
    if (raw.startsWith('【并行会审】')) {
      if (raw.startsWith('【并行会审】analyst')) {
        return { text: '先在手机和笔记本验证主流程，再安排小范围试用，记录失败用例。', calls: [] };
      }
      if (raw.startsWith('【并行会审】reviewer')) {
        return { text: '缺少回退演练记录。应确认旧版本能否读取新数据，并核对安装包来源。', calls: [] };
      }
      return { text: '建议完成双端回归和回退演练再试用。待确认旧版本的数据兼容性与回退负责人。', calls: [] };
    }
    if (raw.startsWith('【修复建议】') && req.tools[0]?.name === 'read_context') {
      return { text: '', calls: [{ id: 'sample-window', name: 'read_context', arguments: '{}' }] };
    }
    if (last.callId === 'sample-window' && raw.includes('"editable":true') && raw.includes("const channel = 'internal';")) {
      return { text: '{"fixes":[{"name":"src/Release.ets","oldText":"const channel = \'internal\';",' +
        '"replacement":"const channel = \'beta\';","reason":"在授权片段内修正渠道配置，保留原变更。"}]}', calls: [] };
    }
    if ((!req.tools.length && raw.startsWith('【修复建议】')) || last.callId === 'sample-window') {
      const selected = req.messages[0].content;
      const explicit = selected.includes('标注内测用途');
      const parts: string[] = [];
      if (selected.includes('src/Release.ets')) {
        parts.push('{"name":"src/Release.ets","replacement":"const stage = \'beta\';","reason":"内测版本应使用 beta 渠道"}');
      }
      if (selected.includes('docs/release.md')) {
        parts.push('{"name":"docs/release.md","replacement":"发布渠道：beta","reason":"同步文档中的发布渠道"}');
      }
      const answer = '{"fixes":[' + parts.join(',') + ']}';
      return { text: explicit ? answer.replace("stage = 'beta';", "stage = 'beta'; // 内测")
        .replace('发布渠道：beta', '发布渠道：beta（内测）') : answer, calls: [] };
    }
    if (!req.tools.length && raw.startsWith('【任务规划】')) {
      const revised = raw.includes('上次交付与反馈');
      return { text: revised ?
        '{"steps":[{"role":"reviewer","task":"找出上版遗漏的回退信息","dependsOn":[]},{"role":"editor","task":"补充回退安排并保留待测说明","dependsOn":[0]}]}' :
        '{"steps":[{"role":"analyst","task":"核对设备验证进度","dependsOn":[]},{"role":"writer","task":"起草内测通知","dependsOn":[]},{"role":"editor","task":"汇总两项结果形成终稿","dependsOn":[0,1]}]}', calls: [] };
    }
    if (raw.startsWith('【计划执行】') && req.tools.length === 1 && req.tools[0].name === 'read_copy') {
      return { text: '', calls: [{ name: 'read_copy', id: 'selected_copy', arguments: '{}' }] };
    }
    if (last.role === 'tool' && last.callId === 'selected_copy') {
      return { text: '已读取指定副本，请结合已知事实核实进度。', calls: [] };
    }
    if (!req.tools.length && raw.startsWith('【计划执行】')) {
      const text = raw.includes('修订并标记') ? '内测文档已更新，设备测试尚未完成。' +
        (raw.includes('上次交付与反馈') || raw.includes('【分支策略】') || raw.includes('补充回退') ||
          raw.includes('异常时回退到上一版。') ? '异常时回退到上一版。' : '') :
        raw.includes('补充回退') ? '异常时回退到上一版。' :
          raw.includes('上次交付与反馈') ? '上版缺少回退说明。' : '文档已完成，设备测试尚未完成。';
      return { text, calls: [] };
    }
    if (!req.tools.length && raw.startsWith('【逐项验收】')) {
      const rollback = raw.includes('异常时回退到上一版。');
      return { text: '{"checks":[{"status":"met","quote":"设备测试尚未完成","reason":"明确说明测试进度"},' +
        (rollback ? '{"status":"met","quote":"回退到上一版","reason":"给出了回退目标"}' :
          '{"status":"missing","quote":"","reason":"未给出回退方案"}') + ']}', calls: [] };
    }
    if (!req.tools.length && raw.includes('离线验收示例')) {
      const result = raw.startsWith('逐项补齐缺漏') ? '发布说明已更新。手机和笔记本回归结果待确认。验收失败时回退到上一稳定版本，发布负责人待指定。' :
        raw.startsWith('起草内容') ? '文档已更新，准备发布。' :
        raw.startsWith('分析要点') ? '清单：说明文档状态、设备回归和回退方案。' :
        raw.startsWith('修订并标记') ? (raw.includes('【分支策略】') ? '发布负责人待确认。手机和笔记本回归尚未完成，异常时先回退至上一稳定版本。' :
          '发布说明已更新。待确认手机和笔记本回归结果。若验收失败，回退到上一稳定版本。') :
        '初稿遗漏设备回归与回退方案，尚无测试通过的证据。';
      return { text: result, calls: [] };
    }
    if (!req.tools.length && raw.includes('【离线演示】')) {
      const result = raw.includes('汇总检查结果') ? (raw.includes('【分支策略】') ? '先完成设备回归。文档已就绪，异常时回退到上一版。' :
          '文档已就绪，发布前仍需完成设备回归。') :
        raw.includes('检查文档') ? '使用说明和变更记录已补齐。' : '还需在手机与笔记本上复测。';
      await new Promise<void>((done) => { setTimeout(done, 2200); });
      if (signal.isCancelled()) throw new Error('Cancelled');
      return { text: result, calls: [] };
    }
    if (last.role === 'user' && raw.startsWith('你的角色是') && raw.includes('仅处理以下任务，不调用工具。')) {
      text = raw.includes('试用') ? '本地演示 · 试用检查\n1. 在手机上走完首次启动与授权。\n2. 在笔记本上检查分栏、键盘和窗口缩放。\n3. 记录异常、设备和复现步骤。' :
        '本地演示已收到独立任务。连接模型后可根据任务要求生成具体成果。';
    } else if (last.role === 'user' && raw.endsWith('查看后台任务') && req.tools.some((t: ToolSpec) => t.name === 'job_list')) {
      return { text: '', calls: [{ id: 'demo-agent', name: 'job_list', arguments: '{}' }] };
    } else if (last.role === 'tool') {
      if (last.callId === 'demo-create-checks' && raw === '已新建 checks.md') {
        return { text: '', calls: [{ id: 'demo-search-checks', name: 'search_files',
          arguments: '{"name":"checks.md","query":"发布检查"}' }] };
      }
      if (last.callId === 'demo-agent') text = raw === 'denied' ? '已取消查看。' : '后台任务\n' + raw;
      else if (last.callId === 'demo-lsp') text = demoAnalysis(raw);
      else if (last.callId === 'demo-create-checks') text = '示例未创建，未发起检索。';
      else if (last.callId === 'demo-search-checks') text = raw.includes('用户可在 @') ?
        '已保留长结果。点击 @ → 工具结果，可以翻页或搜索「第 60 项」。' : '未保留长结果。';
      else if (last.callId === 'demo-patch') text = raw === 'denied' ? '已取消整组修改。' : raw;
      else if (last.callId === 'demo-jobs') text = raw === 'denied' ? '已取消委派。' : '本地演示已结束，可在任务进度中查看每一步。';
      else if (last.callId === 'files') text = raw === 'denied' ? '已取消文件操作。' : raw;
      else text = raw === 'denied' ? '好的，这次没有保存。' : '**已保存。** 你可以在本次会话的待办列表中查看。';
    } else {
      if (['新建示例文件', '修改示例文件', '演示长检索', '演示多文件修改'].includes(raw) &&
        !req.tools.some((t: ToolSpec) => t.name === 'create_file')) {
        return { text: '当前模型没有写入权限，请核对会话权限和文件工具开关。', calls: [] };
      }
      if (raw === '分析工作站代码' && req.tools.some((t: ToolSpec) => t.name === 'lsp')) {
        return { text: '', calls: [{ id: 'demo-lsp', name: 'lsp', arguments: '{"operation":"diagnostics"}' }] };
      }
      if (raw === '演示长检索' && req.tools.some((t: ToolSpec) => t.name === 'create_file')) {
        const entries: string[] = [];
        for (let n = 1; n <= 60; n++) {
          entries.push('发布检查 · 第 ' + n + ' 项 · ' + (n === 60 ? '回退目标为上一个稳定版本，待验证。' : '请核对设备回归结果，记录待确认项。'));
        }
        const sample: BatchFile = { name: 'checks.md', text: entries.join('\n') };
        return { text: '', calls: [{ id: 'demo-create-checks', name: 'create_file', arguments: JSON.stringify(sample) }] };
      }
      if (raw === '演示多文件修改' && req.tools.some((t: ToolSpec) => t.name === 'apply_patch')) {
        return { text: '', calls: [{ id: 'demo-patch', name: 'apply_patch', arguments: JSON.stringify(demoPatch) }] };
      }
      if (raw === '修改示例文件' && req.tools.some((t: ToolSpec) => t.name === 'edit_file')) {
        return { text: '', calls: [{ id: 'files', name: 'edit_file',
          arguments: '{"name":"review.md","oldText":"| 测试 | 待复核 |","newText":"| 测试 | 已通过 |"}' }] };
      }
      if (raw === '演示发布检查' && req.tools.some((t: ToolSpec) => t.name === 'delegate_tasks')) {
        return { text: '', calls: [{ id: 'demo-jobs', name: 'delegate_tasks',
          arguments: '{"tasks":[{"role":"analyst","task":"【离线演示】检查文档是否就绪。"},' +
            '{"role":"reviewer","task":"【离线演示】复核设备覆盖范围。"},' +
            '{"role":"reviewer","task":"【离线演示】汇总检查结果。","dependsOn":[0,1]}]}' }] };
      }
      const lines = raw.replace(/^.*?[:：]\s*/, '').split(/[；;。\n]/)
        .map((s: string) => s.trim().slice(0, 120)).filter((s: string) => s.length > 0).slice(0, 6);
      if (req.tools.some((t: ToolSpec) => t.name === 'list_files') && (raw === '列出文件' || raw.startsWith('读取文件：') || raw.startsWith('新建示例文件'))) {
        if (raw === '列出文件') return { text: '', calls: [{ id: 'files', name: 'list_files', arguments: '{}' }] };
        const doc: BatchFile = { name: 'review.md', text: '## 发布检查\n\n| 项目 | 状态 |\n| --- | --- |\n| 文档 | 已完成 |\n| 测试 | 待复核 |' };
        if (raw.startsWith('读取文件：')) {
          doc.name = raw.slice(5);
          doc.text = undefined;
        }
        return { text: '', calls: [{ id: 'files', name: doc.text ? 'create_file' : 'read_file', arguments: JSON.stringify(doc) }] };
      }
      if (raw.includes('待办') && lines.length > 0) {
        if (!req.tools.some((t: ToolSpec) => t.name === 'save_todos')) text = '会议助手已关闭，请在设置中启用。';
        else {
          const batch: Batch = { items: Array.from(new Set(lines)) };
          return { text: '', calls: [{ id: 'local', name: 'save_todos', arguments: JSON.stringify(batch) }] };
        }
      } else if (raw.includes('整理')) {
        text = '## 记录要点\n' + lines.map((line: string) => '- ' + line).join('\n');
      } else {
        text = '**本地演示**不需要网络。输入“提取待办：整理会议纪要；通知参会人”体验编辑、确认或拒绝。' +
          '\n\n你也可以点击输入框下方的模型名称，连接在线模型后自由提问。';
      }
    }
    for (let i = 0; i < text.length; i += 4) {
      await new Promise<void>((resolve) => { setTimeout(resolve, raw.startsWith('你的角色是') ? 160 : 48); });
      if (signal.isCancelled()) throw new Error('Cancelled');
      delta(text.slice(i, i + 4));
    }
    return { text, calls: [] };
  }
}
