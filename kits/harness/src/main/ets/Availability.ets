import type { PluginRow } from './Catalog';
import type { ServiceInfo } from './AgentLinks';

/** 本地快照只解释状态，不探测网络，不授予权限。 */
export interface ExtensionCheck {
  location: string;
  status: string;
  detail: string;
  action: string;
  available: boolean;
}

function state(location: string, status: string, detail: string, action: string = ''): ExtensionCheck {
  return { location, status, detail, action, available: status === '可用' };
}

export interface ExtensionScope {
  readOnly: boolean;
  presetAllowed: boolean;
}

function restriction(location: string, scope?: ExtensionScope): ExtensionCheck | undefined {
  if (scope?.readOnly) return state(location, '会话只读', '当前会话不能执行此操作。需要时可改为逐次确认。', 'permissions');
  if (scope && !scope.presetAllowed) return state(location, '预设限制', '当前预设没有开放此工具，请核对能力范围。', 'presets');
  return undefined;
}

export function checkPlugin(row: PluginRow, modelReady: boolean, demo: boolean, tools: boolean,
  scope?: ExtensionScope): ExtensionCheck {
  const skill = row.bundle.kind === 'skill';
  const location = skill ? (demo ? '本地演示' : '当前模型') : '本机';
  const detail = skill ? (demo ? '按示例规则整理，不请求在线模型。' : '规则、输入和会话历史可能发送给当前模型。') :
    '拆分内容，写入待办前逐次确认。';
  if (row.blocked === '需启用会议助手') {
    return tools ? state(location, '缺少授权', '请在工具授权中开启会议助手。', 'permissions') :
      state(location, '工具未开启', '请在模型设置中启用工具调用。', 'model');
  }
  if (row.blocked === '工作区已变化') return state(location, row.blocked, '重新读取本机目录后再操作。', 'reload');
  if (row.blocked) return state(location, row.blocked, '当前版本已不可用，请核对目录来源和版本。', 'registry');
  if (!modelReady) return state(location, '未配置模型', '请先完成工作台模型配置。', 'model');
  const limit = skill ? undefined : restriction(location, scope);
  if (limit) return limit;
  if (row.update) return state(location, '更新待确认', '核对新版本的内容，更新后需重新启用。', 'install');
  if (!row.installed) return state(location, '未安装', detail, 'install');
  if (!row.enabled) return state(location, '已停用', detail, 'enable');
  return state(location, '可用', detail, 'use');
}

export function checkNative(id: string, mounted: string[]): ExtensionCheck {
  return mounted.includes(id) ? state('原生 HAR', '可用', '宿主已挂载。具体操作仍需相应权限。') :
    state('原生 HAR', '缺少宿主模块', '请开发者登记对应的原生 HAR，重新构建并安装应用。');
}

/** 对照已发现的工具与当前会话授权，不把登记的地址当作在线证明。 */
export function checkService(service: ServiceInfo | undefined, allowed: boolean, tools: boolean,
  scope?: ExtensionScope): ExtensionCheck {
  if (!service) return state('远程服务', '未连接', '进入服务页，核对地址后手动连接。', 'services');
  if (!tools) return state('远程服务', '工具未开启', '模型使用服务需先启用工具调用。', 'model');
  const limit = restriction('远程服务', scope);
  if (limit) return limit;
  if (!allowed) return state('远程服务', '未授权模型', '已连接，请核对会话预设和服务授权。', 'services');
  return state('远程服务', '可用', '基于上次连接，调用前仍需确认发送的参数。', 'services');
}

/** 工作站页面退出即断开手动连接。独立的代码分析授权不能代替任务审批。 */
export function checkStation(failed: boolean, analysis: boolean): ExtensionCheck {
  if (failed) return state('开发机', '上次请求失败', '检查网络和项目授权。重连后先查最近任务，避免重复执行。', 'projects');
  return state('开发机', analysis ? '已授权分析' : '已登记',
    analysis ? '仅开放已授权的分析工具，运行命令仍需单独确认。' : '手动连接后核对工程、命令和版本，再确认执行。', 'projects');
}

/** 只输出固定分类及计数。不要拼接 ID、URL、异常、模型名称、用户输入或远程文案。 */
export function extensionReport(revision: number, checks: ExtensionCheck[], projects: number): string {
  const counts = ['可用', '未安装', '已停用', '缺少授权', '未配置模型', '工具未开启', '更新待确认',
    '已撤回', '已下架', '目录已过期', '工作区已变化', '缺少宿主模块', '未连接', '未授权模型',
    '会话只读', '预设限制', '已登记', '已授权分析', '上次请求失败'];
  const lines = ['HCompass Harness · ' + new Date().toISOString(), '目录版本 ' + revision + ' · 登记项目 ' + projects];
  let known = 0;
  for (const status of counts) {
    const n = checks.filter((c: ExtensionCheck) => c.status === status).length;
    if (n) lines.push(status + ' ' + n);
    known += n;
  }
  if (checks.length > known) lines.push('其他 ' + (checks.length - known));
  return lines.join('\n');
}
