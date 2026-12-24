import { util } from '@kit.ArkTS';
import { Cancellation, Endpoint, ModelConfig, ModelReply, ModelRequest, ModelChoice, ServiceConfig, Protocol, ProtocolStream, Provider,
  StreamTransport, WireRequest, Message, ToolSpec } from './Contracts';
import { EventStream } from './EventStream';
import { OpenAIChat } from './OpenAIChat';
import { Anthropic } from './Anthropic';
import { Gemini } from './Gemini';
import { Responses } from './Responses';
import { HarmonyTransport } from './HarmonyTransport';
import { HttpStatusError } from './HttpStatusError';

interface ModelItem {
  id?: string;
  name?: string;
}
interface Listing {
  data?: ModelItem[];
  models?: ModelItem[];
}

const PRESETS: Endpoint[] = [
  { provider: 'deepseek', protocol: 'openai-completions', baseURL: 'https://api.deepseek.com' },
  { provider: 'openai', protocol: 'openai-responses', baseURL: 'https://api.openai.com/v1' },
  { provider: 'anthropic', protocol: 'anthropic-messages', baseURL: 'https://api.anthropic.com/v1' },
  { provider: 'google', protocol: 'google-generative-ai', baseURL: 'https://generativelanguage.googleapis.com/v1beta' },
  { provider: 'moonshotai', protocol: 'openai-completions', baseURL: 'https://api.moonshot.cn/v1' },
  { provider: 'zai', protocol: 'openai-completions', baseURL: 'https://open.bigmodel.cn/api/paas/v4' }
];

function endpoint(config: ServiceConfig): Endpoint {
  const provider = config.provider;
  const preset = PRESETS.find((p: Endpoint) => p.provider === provider);
  const protocol = config.protocol ?? preset?.protocol;
  const baseURL = (config.baseURL ?? preset?.baseURL ?? '').replace(/\/+$/, '');
  if (!/^[a-z][a-z0-9_-]{0,63}$/.test(provider) || !protocol ||
    !PRESETS.some((p: Endpoint) => p.protocol === protocol) ||
    !/^https:\/\/[A-Za-z0-9.-]+(:\d{1,5})?(\/[A-Za-z0-9._~-]+)*$/.test(baseURL) ||
    /\/\.{1,2}(\/|$)/.test(baseURL)) throw new Error('Invalid model endpoint');
  return { provider, protocol, baseURL };
}

function checkModel(model: string): void {
  if (!/^[A-Za-z0-9_][A-Za-z0-9_.:\/-]{0,199}$/.test(model) || model.includes('..')) {
    throw new Error('Invalid model ID');
  }
}

export class RequestSignal implements Cancellation {
  private stopped: boolean = false;
  private handlers: Set<() => void> = new Set();
  isCancelled(): boolean { return this.stopped; }
  onCancel(fn: () => void): () => void {
    if (this.stopped) fn();
    else this.handlers.add(fn);
    return (): void => { this.handlers.delete(fn); };
  }
  cancel(): void {
    if (this.stopped) return;
    this.stopped = true;
    this.handlers.forEach((fn: () => void) => {
      try { fn(); } catch (error) { /* 继续取消其余订阅 */ }
    });
    this.handlers.clear();
  }
}

export class LLM implements Provider {
  readonly provider: string;
  readonly model: string;
  readonly protocol: Protocol;
  readonly baseURL: string;
  readonly toolCalling: boolean;
  readonly imageInput?: boolean;
  readonly contextWindow?: number;
  private limit?: number;
  private fallback?: string;
  private transport: StreamTransport;

  private constructor(config: ModelConfig, transport?: StreamTransport) {
    const target = endpoint(config);
    this.provider = target.provider;
    this.protocol = target.protocol;
    this.baseURL = target.baseURL;
    checkModel(config.model);
    this.model = config.model;
    this.imageInput = config.capabilities?.imageInput ?? LLM.imageSupport(target, this.model);
    if (config.fallbackModel) {
      checkModel(config.fallbackModel);
      this.fallback = config.fallbackModel;
    }
    this.toolCalling = config.capabilities?.toolCalling ?? true;
    this.contextWindow = config.capabilities?.contextWindow;
    this.limit = config.capabilities?.maxOutputTokens;
    if (this.limit !== undefined && (!Number.isSafeInteger(this.limit) || this.limit <= 0)) throw new Error('Invalid output limit');
    if (transport) this.transport = transport;
    else if (config.credential) this.transport = new HarmonyTransport(this.baseURL, config.credential);
    else throw new Error('Missing credential resolver');
  }

  /** undefined 表示没有已验证记录。非官方代理不能继承同名模型的能力。 */
  static imageSupport(target: Endpoint, model: string): boolean | undefined {
    if (target.provider !== 'deepseek') return undefined;
    return /^https:\/\/api\.deepseek\.com(\/v1)?\/?$/.test(target.baseURL) &&
      target.protocol === 'openai-completions' && model === 'deepseek-flash';
  }

  static presets(): Endpoint[] {
    return PRESETS.map((p: Endpoint): Endpoint => {
      return { provider: p.provider, protocol: p.protocol, baseURL: p.baseURL };
    });
  }

  static create(config: ModelConfig, transport?: StreamTransport): LLM { return new LLM(config, transport); }

  private codec(delta: (text: string) => void): ProtocolStream {
    if (this.protocol === 'anthropic-messages') return new Anthropic(delta);
    if (this.protocol === 'google-generative-ai') return new Gemini(delta);
    if (this.protocol === 'openai-responses') return new Responses(delta);
    return new OpenAIChat(delta, this.provider === 'deepseek');
  }

  private path(model: string): string {
    if (this.protocol === 'anthropic-messages') return '/messages';
    if (this.protocol === 'openai-responses') return '/responses';
    if (this.protocol === 'google-generative-ai') {
      return '/models/' + encodeURIComponent(model) + ':streamGenerateContent?alt=sse';
    }
    return '/chat/completions';
  }

  static async discover(config: ServiceConfig, signal: Cancellation = new RequestSignal(),
    transport?: StreamTransport): Promise<string[]> {
    const target = endpoint(config);
    let client: StreamTransport;
    if (transport) client = transport;
    else if (config.credential) client = new HarmonyTransport(target.baseURL, config.credential);
    else throw new Error('Missing credential resolver');
    return LLM.readCatalog(target, client, signal);
  }

  async listModels(signal: Cancellation = new RequestSignal()): Promise<string[]> {
    const target: Endpoint = { provider: this.provider, protocol: this.protocol, baseURL: this.baseURL };
    return LLM.readCatalog(target, this.transport, signal);
  }

  private static async readCatalog(target: Endpoint, client: StreamTransport, signal: Cancellation): Promise<string[]> {
    const decoder = util.TextDecoder.create('utf-8', { fatal: true });
    let data = '';
    const wire: WireRequest = { url: target.baseURL + '/models', protocol: target.protocol, method: 'GET', body: '' };
    if (signal.isCancelled()) throw new Error('Cancelled');
    await client.send(wire, (bytes: Uint8Array) => {
      data += decoder.decodeToString(bytes, { stream: true });
      if (data.length > 1048576) throw new Error('Catalog limit');
    }, signal);
    if (signal.isCancelled()) throw new Error('Cancelled');
    const page = JSON.parse(data + decoder.decodeToString(new Uint8Array(0))) as Listing;
    const list = page.data ?? page.models;
    if (!Array.isArray(list)) throw new Error('Model discovery unsupported');
    const names: string[] = [];
    for (const item of list) {
      const id = item.id ?? item.name?.replace(/^models\//, '');
      if (id && !names.includes(id)) names.push(id);
    }
    return names;
  }

  /** 真实发送一条无工具的小请求，可能计费。 */
  async testConnection(signal: Cancellation = new RequestSignal()): Promise<void> {
    const text = await this.chat('Reply only OK.', signal);
    if (!text.trim()) throw new Error('Empty test response');
  }

  async chat(input: string, signal: Cancellation = new RequestSignal()): Promise<string> {
    const reply = await this.stream({ messages: [{ role: 'user', content: input }], tools: [] },
      (value: string) => {}, signal);
    return reply.text;
  }

  async stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    if (signal.isCancelled()) throw new Error('Cancelled');
    if (!this.toolCalling && request.tools.length) throw new Error('Model does not support tools');
    const protocol = this.codec(delta);
    const stream = new EventStream(protocol);
    const wire: WireRequest = { protocol: this.protocol, url: this.baseURL + this.path(this.model),
      method: 'POST', body: protocol.encode(this.model, request, this.limit ?? 0) };
    let open = true;
    try {
      await this.transport.send(wire, (bytes: Uint8Array) => {
        if (open && !signal.isCancelled()) stream.receive(bytes);
      }, signal);
      if (signal.isCancelled()) throw new Error('Cancelled');
      const reply = stream.finish();
      for (const call of reply.calls) {
        if (!request.tools.some((t: ToolSpec) => t.name === call.name)) throw new Error('Unexpected tool');
      }
      return reply;
    } finally {
      open = false;
    }
  }

  forTurn(): Provider {
    if (!this.fallback) return this;
    const backup = LLM.create({ provider: this.provider, baseURL: this.baseURL, protocol: this.protocol,
      model: this.fallback, capabilities: { toolCalling: this.toolCalling, contextWindow: this.contextWindow,
        maxOutputTokens: this.limit } }, this.transport);
    return new TurnModel(this, backup);
  }
}

class TurnModel implements Provider {
  private current: LLM;
  private fallback?: LLM;
  constructor(current: LLM, fallback: LLM) {
    this.current = current;
    this.fallback = fallback;
  }
  async stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    const backup = this.fallback;
    this.fallback = undefined;
    let emitted = false;
    try {
      return await this.current.stream(request, (text: string) => {
        emitted = true;
        delta(text);
      }, signal);
    } catch (error) {
      if (!backup || emitted || signal.isCancelled() || !(error instanceof HttpStatusError) ||
        (error.status !== 429 && error.status !== 503) ||
        request.messages.some((m: Message) => m.role === 'tool' || !!m.image)) throw error as Error;
      this.current = backup;
      return this.current.stream(request, delta, signal);
    }
  }
}

/** 配置修改只影响下一轮。凭据解析器仍在每个请求时取值。 */
export class ModelRouter implements Provider {
  private routes: Map<string, LLM> = new Map();
  private selected: LLM;
  constructor(initial: LLM) {
    this.selected = initial;
    this.register(initial);
  }
  register(client: LLM): void {
    this.routes.forEach((item: LLM) => {
      if (item.provider === client.provider &&
        (item.protocol !== client.protocol || item.baseURL !== client.baseURL)) throw new Error('Provider ID conflict');
    });
    this.routes.set(client.provider + '/' + client.model, client);
    if (client.provider === this.selected.provider && client.model === this.selected.model) this.selected = client;
  }
  models(): ModelChoice[] {
    const result: ModelChoice[] = [];
    this.routes.forEach((client: LLM) => {
      result.push({ provider: client.provider, model: client.model,
        toolCalling: client.toolCalling, selected: client === this.selected });
    });
    return result;
  }
  select(provider: string, model: string): void {
    const client = this.routes.get(provider + '/' + model);
    if (!client) throw new Error('Unknown model');
    this.selected = client;
  }
  forTurn(): Provider { return this.selected.forTurn(); }
  stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    return this.selected.stream(request, delta, signal);
  }
}
