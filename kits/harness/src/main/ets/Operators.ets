import { AgentLinks, ServiceInfo } from './AgentLinks';
import { Cancellation, ToolSpec } from './Contracts';
import { McpEndpoint, Outbound } from './McpClient';

export interface OperatorConfig {
  url: string;
  credential: () => Promise<string>;
  caData?: string;
}

export interface OperatorAction {
  tool: string;
  operation: string;
  resource: string;
  title: string;
  field: string;
  example: string;
}

interface OperatorPage {
  items: OperatorAction[];
  next: number;
}

const OPERATOR_NAMES: string[] = ['operator_ssh', 'operator_ptc', 'operator_document', 'operator_browser', 'operator_desktop'];
const OPERATOR_TITLES: string[] = ['SSH 远程文件和任务', '执行限时 JS 函数体', 'Office 转换、渲染与重算', '浏览器页面操作', '指定窗口控件操作'];

/** Host-owned contracts. Discovery cannot add tools to this endpoint. */
export function operatorEndpoint(config: OperatorConfig): McpEndpoint {
  const specs: ToolSpec[] = [{ name: 'operator_catalog', description: '授权操作目录，next 非零时用其作为 offset 继续查询',
    parameters: '{"type":"object","properties":{"offset":{"type":"integer","minimum":0}},"additionalProperties":false}' }];
  OPERATOR_NAMES.forEach((name: string, i: number) => {
    specs.push({ name, description: OPERATOR_TITLES[i] + '。先查 operator_catalog，仅当 field 非空时填写 value。结果不明时切勿自动重试。',
      parameters: '{"type":"object","properties":{"operation":{"type":"string"},"value":{"type":"string","maxLength":4096}},"required":["operation"],"additionalProperties":false}' });
  });
  return { url: config.url, credential: config.credential, caData: config.caData,
    tools: specs.map((s: ToolSpec) => s.name), modelTools: specs };
}

function operatorLabel(s: string, limit: number): boolean {
  return typeof s === 'string' && s.length <= limit && !/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(s);
}

/** Bound to one service generation. Approved bytes cannot change while review is pending. */
export class OperatorClient {
  private links: AgentLinks;
  private alias: string;
  private generation: number;
  private granted: Map<string, string> = new Map();
  private busy: boolean = false;

  constructor(links: AgentLinks, service: ServiceInfo) {
    this.links = links;
    this.alias = service.alias;
    this.generation = service.generation;
  }

  private current(): ServiceInfo {
    const service = this.links.list().find((s: ServiceInfo) => s.alias === this.alias && s.generation === this.generation);
    if (!service) throw new Error('Reconnect required');
    return service;
  }

  async list(signal: Cancellation): Promise<OperatorAction[]> {
    if (this.busy) throw new Error('Busy');
    this.busy = true;
    this.granted.clear();
    try {
      const service = this.current();
      const rows: OperatorAction[] = [];
      const keys: Map<string, string> = new Map();
      let offset = 0;
      do {
        const body = await this.links.call(this.alias, this.generation, 'operator_catalog', JSON.stringify({ offset }), signal);
        const page = JSON.parse(body) as OperatorPage;
        if (!Array.isArray(page.items) || !page.items.length || rows.length + page.items.length > 48) throw new Error('Invalid page');
        for (const row of page.items) {
          if (!OPERATOR_NAMES.includes(row.tool) || !service.tools.some((t: ToolSpec) => t.name === row.tool) ||
            typeof row.operation !== 'string' || !/^[a-zA-Z][a-zA-Z0-9_-]{0,47}\.[a-zA-Z][a-zA-Z0-9_-]{0,47}$/.test(row.operation) ||
            keys.has(row.operation) || !operatorLabel(row.title, 100) || !row.title.trim() ||
            !operatorLabel(row.resource, 64) || !row.resource.trim() || !operatorLabel(row.field, 180) ||
            typeof row.example !== 'string' || row.example.length > 500) throw new Error('Invalid operation');
          keys.set(row.operation, JSON.stringify(row));
          rows.push(row);
        }
        if (page.next !== 0 && page.next !== rows.length) throw new Error('Invalid offset');
        offset = page.next;
      } while (offset !== 0);
      this.granted = keys;
      return rows;
    } finally { this.busy = false; }
  }

  preview(row: OperatorAction, value: string): Outbound {
    if (this.granted.get(row.operation) !== JSON.stringify(row) || typeof value !== 'string' ||
      (row.field ? !value.trim() : value !== '') || value.length > 4096 || /[\u0000\u202a-\u202e\u2066-\u2069]/.test(value)) {
      throw new Error('Invalid input');
    }
    const args: Record<string, string> = { 'operation': row.operation };
    if (row.field) args['value'] = value;
    const input = JSON.stringify(args);
    if (input.length > 8192) throw new Error('Input too large');
    return { url: this.current().url, tool: row.tool, input };
  }

  async run(row: OperatorAction, value: string, approve: (request: Outbound) => Promise<boolean>, signal: Cancellation): Promise<string> {
    if (this.busy || signal.isCancelled()) throw new Error('Unavailable');
    const request = this.preview(row, value);
    const deadline = Date.now() + 60000;
    this.busy = true;
    try {
      if (await approve({ url: request.url, tool: request.tool, input: request.input }) !== true ||
        signal.isCancelled() || Date.now() >= deadline) throw new Error('Denied');
      return await this.links.call(this.alias, this.generation, request.tool, request.input, signal);
    } finally { this.busy = false; }
  }
}
