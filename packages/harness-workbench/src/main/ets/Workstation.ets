import { validProjectName } from './Project';
import { Evidence, FileVersion } from './Jobs';
import { McpEndpoint, ToolSpec } from '@codelably/harness';

const requestProperty = '"requestId":{"type":"string","pattern":"^[a-zA-Z0-9_-]{8,64}$"}';
const jobProperty = '"jobId":{"type":"integer","minimum":1,"maximum":2147483647}';

export function validWorkstationArgs(name: string, value: Object, manual: boolean = false): boolean {
  if (name === 'hcompass_workspace' || name === 'hcompass_stage' || name === 'hcompass_review') return false;
  const args = value as Record<string, string | number>;
  const fields = Object.keys(args);
  const key = args['requestId'];
  const job = args['jobId'];
  const delay = args['delaySeconds'];
  if (key !== undefined && (typeof key !== 'string' || !/^[a-zA-Z0-9_-]{8,64}$/.test(key))) return false;
  if (job !== undefined && (typeof job !== 'number' || !Number.isInteger(job) || job < 1 || job > 2147483647)) return false;
  if (name === 'hcompass_cases' || name === 'hcompass_delivery' || name === 'hcompass_terminal' || name === 'hcompass_language' || name === 'hcompass_project' || name === 'hcompass_output') return false;
  if (name === 'hcompass_run') {
    return manual && !!key && fields.length === 4 && typeof args['command'] === 'string' &&
      typeof args['variant'] === 'string' && typeof args['revision'] === 'string' &&
      /^[a-z][a-z0-9_-]{0,31}$/.test(String(args['command'])) &&
      /^[a-z][a-z0-9_-]{0,31}$/.test(String(args['variant'])) && /^[a-f0-9]{64}$/.test(String(args['revision']));
  }
  if (name === 'hcompass_git_status') return fields.length === 0;
  if (name === 'hcompass_cancel') return job !== undefined && (fields.length === 1 || (manual && fields.length === 2 && key !== undefined));
  if (name === 'hcompass_result') return !fields.length || (fields.length === 1 && (job !== undefined || key !== undefined));
  if (name === 'hcompass_test' || name === 'hcompass_build') {
    return !!key && fields.every((field: string) => field === 'requestId' || field === 'delaySeconds') &&
      (delay === undefined || (typeof delay === 'number' && Number.isInteger(delay) && delay >= 0 && delay <= 86400));
  }
  return true;
}

/** 模型提交任务必填幂等标识。旧版手动客户端仍可用空参数立即执行。 */
export function workstationEndpoint(url: string, credential: () => Promise<string>, jobs: boolean = false,
  caData?: string, staging: boolean = false, readFiles: boolean = false): McpEndpoint {
  const parameters = '{"type":"object","properties":{},"additionalProperties":false}';
  const tools: ToolSpec[] = [
    { name: 'hcompass_git_status', description: '统计工作站 HCompass 仓库变更项数，不包含会话副本。', parameters }
  ];
  if (jobs) {
    const start = '{"type":"object","properties":{' + requestProperty +
      ',"delaySeconds":{"type":"integer","minimum":0,"maximum":86400}},"required":["requestId"],"additionalProperties":false}';
    const hint = '。新任务使用唯一 requestId，重试复用原标识。delaySeconds 可选，默认立即执行。';
    tools.push({ name: 'hcompass_test', description: '运行工作台单元测试' + hint, parameters: start });
    tools.push({ name: 'hcompass_build', description: '在工作站构建工作台 Release HAR' + hint, parameters: start });
    tools.push({ name: 'hcompass_result', description: '用 jobId 或 requestId 查询状态，二选一。省略时查询最新任务。',
      parameters: '{"type":"object","properties":{' + requestProperty + ',' + jobProperty + '},"additionalProperties":false}' });
    tools.push({ name: 'hcompass_cancel', description: '只取消尚未执行的工作站任务。',
      parameters: '{"type":"object","properties":{' + jobProperty + '},"required":["jobId"],"additionalProperties":false}' });
  }
  const names = tools.map((spec: ToolSpec) => spec.name);
  if (jobs && staging) names.push('hcompass_stage', 'hcompass_review');
  if (readFiles) names.push('hcompass_workspace');
  return { url, credential, caData, tools: names, modelTools: tools };
}

export function workstationRecord(url: string, output: string): Evidence | undefined {
  if (!/^https:\/\/[a-zA-Z0-9.-]+(:\d{1,5})?(\/[a-zA-Z0-9_./-]*)?$/.test(url) || output.length > 2048) return undefined;
  const lines = output.trim().split(/\r?\n/);
  if (lines[0].startsWith('review ')) return isolatedRecord(url, lines);
  const head = /^(hcompass_test|hcompass_build) #([1-9]\d*) (passed|failed|interrupted|cancelled)$/.exec(lines[0]);
  if (!head) return undefined;
  const ended = lines.find((line: string) => /^ended \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(line));
  if (!ended || !Number.isFinite(Date.parse(ended.slice(6)))) return undefined;
  const files: FileVersion[] = [];
  let detail = lines[0] + '\n' + ended;
  if (head[3] === 'passed') {
    const last = lines[lines.length - 1];
    if (head[1] === 'hcompass_build') {
      if (!last.startsWith('harness_workbench-' + head[2] + '.har ') ||
        !/^harness_workbench-\d+\.har [1-9]\d* bytes SHA256 [a-f0-9]{64}$/.test(last)) return undefined;
    } else if (!/^# tests \d+, # pass \d+, # fail 0, # skipped \d+$/.test(last)) return undefined;
    const metadata = lines.slice(lines.indexOf(ended) + 1, -1);
    if (metadata.length) {
      const revision = /^git ([a-f0-9]{40}|[a-f0-9]{64}) (clean|dirty) (stable|changed)$/.exec(metadata[0]);
      if (!revision || metadata.length > 7 || (revision[3] === 'changed' && metadata.length > 1)) return undefined;
      detail += '\nGit ' + revision[1] + (revision[2] === 'dirty' ? ' · 有本地改动' : ' · 干净') +
        (revision[3] === 'stable' ? ' · 前后采样一致' : ' · 检查期间有变化，无法核对');
      for (const line of metadata.slice(1)) {
        const file = /^file ([a-f0-9]{64}) (.+)$/.exec(line);
        if (!file || !validProjectName(file[2])) return undefined;
        const name = file[2];
        if (files.some((item: FileVersion) => item.name.toLowerCase() === name.toLowerCase())) return undefined;
        files.push({ name, digest: file[1] });
      }
    }
    detail += '\n' + last;
  }
  return { source: url, captured: Date.now(), detail, files };
}

function diagnosticSummary(phase: string, entries: string[]): string[] {
  const issues: string[] = [];
  if (entries.length > 4 || new Set(entries).size !== entries.length) throw new Error('Invalid diagnostics');
  for (const entry of entries) {
    const test = /^diagnostic (test|assertion) ([1-9]\d{0,5}) 0 0$/.exec(entry);
    const loc = /^diagnostic (syntax|missing|type|arkts) ([0-6]) ([1-9]\d{0,5}) ([1-9]\d{0,5})$/.exec(entry);
    if (phase === 'test' && test) {
      issues.push('测试 #' + test[2] + (test[1] === 'assertion' ? ' · 断言失败' : ' · 执行失败'));
    } else if (phase === 'build' && loc) {
      const kind = loc[1] === 'syntax' ? '语法错误' : loc[1] === 'missing' ? '引用未解析' :
        loc[1] === 'type' ? '类型不匹配' : '编译错误';
      issues.push((loc[2] === '0' ? '文件未定位' : '变更文件 #' + loc[2]) + ' · 第 ' + loc[3] +
        ' 行，第 ' + loc[4] + ' 列 · ' + kind);
    } else throw new Error('Unexpected diagnostic');
  }
  return issues;
}

function isolatedRecord(url: string, lines: string[]): Evidence | undefined {
  const header = /^review ([a-f0-9]{64}) (passed|failed)$/.exec(lines[0]);
  if (!header || lines.length < 5 || !/^head ([a-f0-9]{40}|[a-f0-9]{64})$/.test(lines[1]) ||
    !/^ended \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(lines[2]) ||
    !Number.isFinite(Date.parse(lines[2].slice(6))) || !/^mode (test|test-build)$/.test(lines[3])) return undefined;
  const build = lines[3] === 'mode test-build';
  const passed = header[2] === 'passed';
  const retried = lines[4] === 'retry test 1';
  let next = retried ? 5 : 4;
  const pipeline = /^pipeline ([a-f0-9]{64})$/.exec(lines[next]);
  if (pipeline) next++;
  const native = /^hypium (device|local) (\d{1,6}) (\d{1,6}) (\d{1,6})(?: ([a-f0-9]{64}) ([a-f0-9]{64}) ([1-9]\d{0,5}) ([1-9]\d{0,5}))?$/.exec(lines[next]);
  if (native) {
    if (!pipeline || (passed && native[3] !== '0') || (native[5] && native[3] === '0')) return undefined;
    next++;
  }
  const counts = /^# tests ([1-9]\d*), # pass ([1-9]\d*), # fail 0, # skipped (\d+)$/.exec(lines[next]);
  if (counts) {
    if (Number(counts[1]) !== Number(counts[2]) + Number(counts[3])) return undefined;
    next++;
  }
  if (native && (native[3] === '0' ? !counts || native[2] !== counts[2] || native[4] !== counts[3] :
    !!counts || lines[next] !== 'failure test' || !lines[next + 1]?.startsWith('diagnostic '))) return undefined;
  let detail = '隔离验证 · ' + (passed ? '通过' : '失败') + (build ? ' · 测试与构建' : ' · 仅测试') +
    '\n变更集 ' + header[1] + '\nGit ' + lines[1].slice(5) + '\n' + lines[2] + (counts ? '\n' + counts[0] : '') +
    (native ? '\n' + (native[1] === 'local' ? 'Hvigor 本地' : 'Hypium 模拟器') + ' · 通过 ' + native[2] +
      ' · 失败 ' + native[3] + ' · 跳过 ' + native[4] + (native[7] ? '\n首个失败位置 ' + native[7] + ':' + native[8] : '') : '') +
    (pipeline ? '\n验证方案 ' + pipeline[1].slice(0, 12) : '') +
    (retried ? '\n首次单测失败 · 已重新隔离复跑一次，请核实稳定性' : '');
  const files: FileVersion[] = [];
  let failure = '';
  let issues: string[] = [];
  let feedback = build ? '工作台单测与 HAR 构建通过' : '工作台单测通过，未执行构建';
  if (pipeline) feedback = build ? '项目测试与构建通过' : '项目测试通过，未执行构建';
  if (!passed) {
    if (lines.length < next + 1) return undefined;
    const phase = lines[next].slice(8);
    const phases: string[] = ['checkout','baseline','test','install','build','integrity','cleanup'];
    const labels: string[] = ['创建工作树','核对基线',pipeline ? '项目测试' : '工作台单测','安装依赖',pipeline ? '项目构建' : '构建 HAR','核对修改结果','清理工作树'];
    const pos = phases.indexOf(phase);
    if (pos < 0 || lines[next] !== 'failure ' + phase ||
      ((phase === 'install' || phase === 'build') && (!build || !counts)) ||
      (phase === 'integrity' && !counts) || (pos < 3 && counts)) return undefined;
    try { issues = diagnosticSummary(phase, lines.slice(next + 1)); } catch (err) { return undefined; }
    failure = phase;
    feedback = '隔离验证在「' + labels[pos] + '」阶段失败，请在开发机核查';
    detail += '\n' + feedback + (issues.length ? '\n' + issues.join('\n') : '');
  } else {
    if (!counts) return undefined;
    if (build) {
      if (!/^(har|hap) [1-9]\d* [a-f0-9]{64}\.\1$/.test(lines[next]) ||
        (!pipeline && !lines[next].startsWith('har '))) return undefined;
      detail += '\n' + lines[next++];
    }
    if (lines.length - next < 1 || lines.length - next > 6) return undefined;
    for (const line of lines.slice(next)) {
      const match = /^file ([a-f0-9]{64}) (.+)$/.exec(line);
      if (!match || !validProjectName(match[2])) return undefined;
      const name = match[2];
      if (files.some((item: FileVersion) => item.name.toLowerCase() === name.toLowerCase())) return undefined;
      files.push({ name, digest: match[1] });
    }
  }
  if (retried) feedback = '首次单测失败，重新隔离复跑一次。' + feedback;
  return { source: url, captured: Date.now(), detail, files, changeId: header[1], feedback, failure, issues, head: lines[1].slice(5) };
}

export interface StationFile {
  name: string;
  sha256: string;
  length: number;
}

export interface StationRequest {
  command?: string;
  variant?: string;
  requestId: string;
  tool: string;
}

export interface StationJob {
  requestId: string;
  jobId: number;
  state: string;
}

interface StationChunk {
  offset: number;
  text: string;
  changed?: boolean;
}

export function stationFiles(value: string, limit: number = 6): StationFile[] {
  const entries = JSON.parse(value) as StationFile[];
  const names = new Set<string>();
  if (!Array.isArray(entries) || entries.length > limit) throw new Error('Invalid selection');
  for (const item of entries) {
    if (!item || !validProjectName(item.name) || names.has(item.name.toLowerCase()) ||
      typeof item.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(item.sha256) ||
      !Number.isInteger(item.length) || item.length < 0 || item.length > 65536) throw new Error('Invalid entry');
    names.add(item.name.toLowerCase());
  }
  return entries;
}

export async function stationText(file: StationFile, fetchPage: (offset: number) => Promise<string>,
  digest: (text: string) => string): Promise<string> {
  let text = '';
  let pages = 0;
  do {
    if (++pages > 64) throw new Error('Too many pages');
    const part = JSON.parse(await fetchPage(text.length)) as StationChunk;
    if (part.changed) throw new Error('Version changed');
    if (part.offset !== text.length || typeof part.text !== 'string' || (!part.text && file.length > 0) ||
      text.length + part.text.length > file.length) throw new Error('Invalid page');
    text += part.text;
  } while (text.length < file.length);
  if (digest(text) !== file.sha256) throw new Error('Version changed');
  return text;
}

export function stationJob(output: string): StationJob | undefined {
  const match = /^hcompass_(?:test|build) #([1-9]\d{0,9}) (queued|running|stopping|cancelled|interrupted|passed|failed)\r?\nrequestId ([a-zA-Z0-9_-]{8,64})(?:\r?\n|$)/.exec(output);
  if (!match || Number(match[1]) > 2147483647) return undefined;
  return { jobId: Number(match[1]), state: match[2], requestId: match[3] };
}

export function stationTitle(name: string): string {
  switch (name) {
    case 'hcompass_git_status': return '查看 Git 状态';
    case 'hcompass_workspace': return '浏览项目文件';
    case 'hcompass_test': return '运行单元测试';
    case 'hcompass_build': return '构建 Release HAR';
    case 'hcompass_result': return '核对任务结果';
    case 'hcompass_cancel': return '取消任务';
    case 'hcompass_stage': return '暂存变更集';
    case 'hcompass_review': return '查询隔离验证';
    default: return name;
  }
}

export function stationSummary(job: StationJob, output: string): string {
  const lines = output.split(/\r?\n/);
  const states: string[] = ['queued', 'running', 'stopping', 'cancelled', 'interrupted', 'passed', 'failed'];
  const labels: string[] = ['排队中', '运行中', '正在停止', '已取消', '执行中断', '通过', '失败'];
  const notes: string[] = [stationTitle(lines[0].split(' ')[0]) + '  #' + job.jobId + '  ·  ' + labels[states.indexOf(job.state)]];
  for (const line of lines) {
    const time = /^(queued|due|started|ended) (\S+)$/.exec(line);
    if (time && Number.isFinite(Date.parse(time[2]))) {
      const label = time[1] === 'queued' ? '提交' : time[1] === 'due' ? '预约' : time[1] === 'started' ? '开始' : '结束';
      if (time[1] !== 'due' || !lines.includes('queued ' + time[2])) {
        notes.push(label + '  ' + new Date(time[2]).toLocaleString());
      }
    }
    if (/^git [0-9a-f]+ (dirty|clean) changed$/.test(line)) notes.push('构建或测试期间检测到变化，无法核对文件版本。');
    if (/^git [0-9a-f]+ (dirty|clean) stable$/.test(line)) notes.push('前后采样一致 · Git ' + line.slice(4, 14));
    const artifact = /^(harness_workbench-\d+\.har) (\d+) bytes SHA256 [a-f0-9]{64}$/.exec(line);
    if (artifact) notes.push(artifact[1] + ' · ' + Math.ceil(Number(artifact[2]) / 1024) + ' KiB');
    const tests = /^# tests (\d+), # pass (\d+), # fail 0, # skipped (\d+)$/.exec(line);
    if (tests) notes.push('测试 ' + tests[1] + ' 项，通过 ' + tests[2] + ' 项，跳过 ' + tests[3] + ' 项');
  }
  if (job.state === 'interrupted') notes.push('请先在开发机核对进程和产物，再决定是否重新提交。');
  if (job.state === 'failed') notes.push('请在工作站检查 failed-' + job.jobId + '.log 或构建日志。');
  if (job.state === 'stopping') notes.push('等待当前子进程结束。此时不会启动下一项任务。');
  return notes.join('\n');
}
