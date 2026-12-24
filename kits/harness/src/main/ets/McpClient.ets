import { Cancellation, ToolSpec } from './Contracts';
import { TurnSignal } from './Signal';
import { checkEndpoint, RemoteHttp, RemoteRequest, RemoteResponse, RemoteTransport } from './Remote';

const VERSION = '2025-06-18';
export interface McpEndpoint {
  url: string;
  tools: string[];
  /** 仅这些宿主审查的契约可选择交给模型。 */
  modelTools?: ToolSpec[];
  /** 宿主可为此端点提供单个 PEM CA 证书。 */
  caData?: string;
  credential?: () => Promise<string>;
}

interface McpTool {
  name: string;
  inputSchema: Object;
}
interface Part { type: string; text: string; }
interface Capabilities { tools?: Object; }
interface Result {
  capabilities?: Capabilities;
  protocolVersion?: string;
  tools?: McpTool[];
  nextCursor?: string;
  content?: Part[];
  isError?: boolean;
}
interface ResponseFrame {
  method?: string;
  id: number;
  jsonrpc: string;
  result: Result;
  error?: Object;
}
interface ClientInfo { name: string; version: string; }
interface Params {
  requestId?: number;
  protocolVersion?: string;
  capabilities?: Capabilities;
  clientInfo?: ClientInfo;
  name?: string;
  arguments?: Object;
  cursor?: string;
}
interface RequestFrame {
  jsonrpc: string;
  id?: number;
  method: string;
  params: Params;
}

export interface Outbound {
  url: string;
  tool: string;
  input: string;
}

// Streamable HTTP 的有限 POST 响应。仅接受单个完整应答，忽略心跳和通知。
function readFrame(body: string): ResponseFrame {
  if (body.trimStart().startsWith('{')) return JSON.parse(body) as ResponseFrame;
  let frame: ResponseFrame | undefined = undefined;
  const parts = body.replace(/\r\n?/g, '\n').split('\n\n');
  if (parts.length > 128 || parts[parts.length - 1].trim()) throw new Error('Incomplete SSE');
  for (const part of parts) {
    const lines = part.split('\n').filter((line: string) => line.startsWith('data:'));
    if (!lines.length) continue;
    const payload = lines.map((line: string) => line.slice(5).replace(/^ /, '')).join('\n');
    const event = JSON.parse(payload) as ResponseFrame;
    if (event.jsonrpc === '2.0' && event.id === undefined && event.method?.startsWith('notifications/')) continue;
    if (frame) throw new Error('Multiple replies');
    frame = event;
  }
  if (!frame) throw new Error('Missing reply');
  return frame;
}

/** 远程 JSON 与 SSE 响应子集。连接只属于发起它的宿主页面，工具调用不做重试。 */
export class McpClient {
  private endpoint: McpEndpoint;
  private transport: RemoteTransport;
  private serial: number = 0;
  private session: string = '';
  private generation: number = 0;
  private available: string[] = [];
  private busy: boolean = false;

  constructor(endpoint: McpEndpoint, transport: RemoteTransport = new RemoteHttp()) {
    checkEndpoint(endpoint.url);
    if (endpoint.caData !== undefined && (endpoint.caData.length > 8000 ||
      !/^-----BEGIN CERTIFICATE-----[A-Za-z0-9+/=\r\n]+-----END CERTIFICATE-----\s*$/.test(endpoint.caData))) {
      throw new Error('Expected a single CA certificate');
    }
    this.endpoint = { url: endpoint.url, caData: endpoint.caData, tools: endpoint.tools.slice(), credential: endpoint.credential };
    this.transport = transport;
  }

  disconnect(): void {
    this.generation++;
    this.available = [];
    this.session = '';
  }

  // Destroying a HarmonyOS HTTP handle may leave the peer running. Notify the
  // same session with the original request id, without renewing credentials.
  private async cancelOperation(request: RemoteRequest, requestId: number): Promise<void> {
    const stop = new TurnSignal();
    const timer = setTimeout(() => stop.cancel(), 3000);
    const frame: RequestFrame = { jsonrpc: '2.0', method: 'notifications/cancelled', params: { requestId } };
    try {
      await this.transport.exchange({ url: request.url, body: JSON.stringify(frame), session: request.session,
        version: request.version, token: request.token, caData: request.caData }, stop);
    } catch (e) {
      // Cancellation is best effort. The caller still reports an unknown result.
    } finally { clearTimeout(timer); }
  }

  private async send(method: string, params: Params, signal: Cancellation, generation: number, deadline: number = 0): Promise<Result> {
    const init = method === 'initialize';
    const notify = method === 'notifications/initialized';
    const frame: RequestFrame = { jsonrpc: '2.0', method, params };
    if (!notify) frame.id = ++this.serial;
    const token = this.endpoint.credential ? await this.endpoint.credential() : '';
    if (generation !== this.generation || signal.isCancelled() || (deadline > 0 && Date.now() >= deadline)) {
      throw new Error('Disconnected');
    }
    const request: RemoteRequest = { url: this.endpoint.url, body: JSON.stringify(frame),
      version: init ? '' : VERSION, session: this.session, token, caData: this.endpoint.caData };
    const requestId = frame.id ?? 0;
    let remove: (() => void) | undefined;
    if (method === 'tools/call' && request.session && params.name?.startsWith('operator_')) {
      remove = signal.onCancel(() => { this.cancelOperation(request, requestId); });
    }
    let response: RemoteResponse;
    try { response = await this.transport.exchange(request, signal); }
    finally { remove?.(); }
    if (generation !== this.generation || signal.isCancelled()) throw new Error('Disconnected');
    if (notify && response.status === 202) return {};
    if (notify || response.status !== 200 || typeof response.body !== 'string' || response.body.length > 196608) {
      throw new Error('MCP transport failed');
    }
    const data = readFrame(response.body);
    if (data.jsonrpc !== '2.0' || data.id !== frame.id || data.error !== undefined ||
      !data.result || typeof data.result !== 'object' || Array.isArray(data.result)) throw new Error('MCP response failed');
    if (init) {
      if (response.session && (typeof response.session !== 'string' || !/^[!-~]{1,256}$/.test(response.session))) {
        throw new Error('Invalid session');
      }
      this.session = response.session;
    }
    return data.result;
  }

  async discover(signal: Cancellation): Promise<string[]> {
    if (this.busy) throw new Error('Busy');
    this.disconnect();
    this.busy = true;
    const generation = this.generation;
    try {
      const init = await this.send('initialize', { protocolVersion: VERSION, capabilities: {},
        clientInfo: { name: 'hcompass-harness', version: '1.0.0' } }, signal, generation);
      if (init.protocolVersion !== VERSION || !init.capabilities?.tools) throw new Error('Unsupported server');
      await this.send('notifications/initialized', {}, signal, generation);
      const names: string[] = [];
      let cursor: string | undefined = undefined;
      for (let i = 0; i < 4; i++) {
        const page: Result = await this.send('tools/list', { cursor }, signal, generation);
        if (!Array.isArray(page.tools) || page.tools.length > 128) throw new Error('Invalid page');
        for (const tool of page.tools as McpTool[]) {
          if (typeof tool.name !== 'string' || !/^[a-zA-Z0-9_.-]{1,64}$/.test(tool.name) ||
            !this.endpoint.tools.includes(tool.name)) continue;
          if (!tool.inputSchema || names.includes(tool.name)) throw new Error('Ambiguous tool');
          names.push(tool.name);
        }
        cursor = page.nextCursor;
        if (!cursor) break;
        if (typeof cursor !== 'string' || cursor.length > 512 || i === 3) throw new Error('Pagination limit');
      }
      if (generation !== this.generation || signal.isCancelled()) throw new Error('Disconnected');
      this.available = names;
      return names.slice();
    } catch (err) {
      this.disconnect();
      throw new Error('Discovery failed');
    } finally { this.busy = false; }
  }

  async call(name: string, input: string, approve: (outbound: Outbound) => Promise<boolean>,
    signal: Cancellation, maxChars: number = 8192, markTruncation: boolean = false): Promise<string> {
    if (!Number.isSafeInteger(maxChars) || maxChars < 1 || maxChars > 196608) throw new Error('Invalid limit');
    if (this.busy || !this.available.includes(name) || signal.isCancelled() || input.length > 8192) throw new Error('Unavailable');
    const args = JSON.parse(input) as Object;
    if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error('Expected JSON object');
    const generation = this.generation;
    const deadline = Date.now() + 60000;
    this.busy = true;
    try {
      const granted = await approve({ url: this.endpoint.url, tool: name, input: JSON.stringify(args) });
      if (granted !== true || signal.isCancelled() || generation !== this.generation || Date.now() >= deadline) {
        throw new Error('Denied');
      }
      try {
        const result = await this.send('tools/call', { name, arguments: args }, signal, generation, deadline);
        if (result.isError || !Array.isArray(result.content) || !result.content.length ||
          !result.content.every((p: Part) => p.type === 'text' && typeof p.text === 'string')) throw new Error('Invalid result');
        const value = result.content.map((p: Part) => p.text).join('\n');
        if (!markTruncation || value.length <= maxChars) return value.slice(0, maxChars);
        const marker = '\n[MCP 客户端结果已截断]';
        if (maxChars <= marker.length) return '…';
        return value.slice(0, maxChars - marker.length).replace(/[\uD800-\uDBFF]$/, '') + marker;
      } catch (error) {
        this.disconnect();
        throw new Error('Remote result unknown');
      }
    } finally { this.busy = false; }
  }
}
