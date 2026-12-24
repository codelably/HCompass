import { Cancellation, ToolSpec } from './Contracts';
import { McpClient, McpEndpoint } from './McpClient';
import { RemoteTransport } from './Remote';

export interface ServiceInfo {
  alias: string;
  url: string;
  generation: number;
  tools: ToolSpec[];
}

interface LiveService {
  info: ServiceInfo;
  client: McpClient;
}

export interface WebCitation {
  ref: string;
  title: string;
  url: string;
  excerpt: string;
}

export interface WebProvider {
  origin: string;
  search(query: string, signal: Cancellation): Promise<WebCitation[]>;
  read(url: string, signal: Cancellation): Promise<string>;
}

function safePage(origin: string, url: string): boolean {
  return /^https:\/\/[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(origin) && typeof url === 'string' &&
    url.startsWith(origin + '/') && url.length <= 420 && !/[\s\\<>"\u0000-\u001f]/.test(url);
}

/** 连接器和网页引用只驻留在当前会话。远程响应不决定工具描述和授权。 */
export class AgentLinks {
  private changed: () => void;

  constructor(changed: () => void = () => {}) { this.changed = changed; }

  private clients: Map<string, LiveService> = new Map();
  private pending: Map<string, McpClient> = new Map();
  private serial: number = 0;
  private pages: WebCitation[] = [];
  private web?: WebProvider;
  private origin: string = '';

  list(): ServiceInfo[] {
    return Array.from(this.clients.values()).map((c: LiveService) => JSON.parse(JSON.stringify(c.info)) as ServiceInfo);
  }

  async connect(alias: string, endpoint: McpEndpoint, signal: Cancellation, transport?: RemoteTransport): Promise<void> {
    if (!/^[a-z][a-z0-9_-]{0,23}$/.test(alias) || this.pending.has(alias) || this.clients.has(alias) ||
      this.clients.size + this.pending.size >= 8 || !endpoint.modelTools?.length) throw new Error('Invalid connector');
    const url = endpoint.url;
    const specs = JSON.parse(JSON.stringify(endpoint.modelTools)) as ToolSpec[];
    if (specs.length > 32 || new Set<string>(specs.map((t: ToolSpec) => t.name)).size !== specs.length ||
      specs.some((s: ToolSpec) => !endpoint.tools.includes(s.name) || s.description.length > 512 ||
        s.parameters.length > 1024 || !JSON.parse(s.parameters))) throw new Error('Invalid connector contract');
    const client = new McpClient(endpoint, transport);
    this.pending.set(alias, client);
    try {
      const names = await client.discover(signal);
      const tools = specs.filter((t: ToolSpec) => names.includes(t.name));
      if (!tools.length || this.pending.get(alias) !== client || signal.isCancelled()) throw new Error('Unavailable');
      this.clients.set(alias, { info: { alias, url, generation: ++this.serial, tools }, client });
      this.changed();
    } finally { if (this.pending.get(alias) === client) this.pending.delete(alias); }
  }

  disconnect(alias: string): void {
    this.pending.get(alias)?.disconnect();
    this.pending.delete(alias);
    this.clients.get(alias)?.client.disconnect();
    const removed = this.clients.delete(alias);
    if (this.web instanceof LearnWeb && this.web.alias === alias) this.setWeb();
    if (removed) this.changed();
  }

  async call(alias: string, generation: number, tool: string, input: string, signal: Cancellation): Promise<string> {
    const entry = this.clients.get(alias);
    if (!entry || generation !== entry.info.generation ||
      !entry.info.tools.some((t: ToolSpec) => t.name === tool)) throw new Error('Stale connector');
    const learn = entry.info.url === 'https://learn.microsoft.com/api/mcp';
    if (learn && tool === 'microsoft_docs_fetch' && !safePage('https://learn.microsoft.com', (JSON.parse(input) as Record<string, string>)['url'])) {
      throw new Error('Invalid source');
    }
    try {
      const result = await entry.client.call(tool, input, async () => this.clients.get(alias) === entry, signal,
        learn && tool === 'microsoft_docs_search' ? 196608 : 8192);
      if (this.clients.get(alias) !== entry || signal.isCancelled()) throw new Error('Revoked');
      return result;
    } catch (e) {
      if (this.clients.get(alias) === entry) this.disconnect(alias);
      throw new Error('Reconnect required');
    }
  }

  close(): void {
    this.setWeb();
    for (const name of Array.from(this.pending.keys()).concat(Array.from(this.clients.keys()))) this.disconnect(name);
  }

  setWeb(source?: WebProvider): void {
    if (source && !safePage(source.origin, source.origin + '/')) throw new Error('Invalid origin');
    this.web = source;
    this.origin = source?.origin ?? '';
    this.pages = [];
    this.serial++;
  }

  source(): string { return this.origin; }
  citations(): WebCitation[] { return JSON.parse(JSON.stringify(this.pages)) as WebCitation[]; }

  async search(query: string, signal: Cancellation): Promise<WebCitation[]> {
    const web = this.web;
    if (!web || signal.isCancelled() || !query.trim() || query.length > 180) throw new Error('Invalid query');
    const serial = this.serial;
    const hits = await web.search(query.trim(), signal);
    if (web !== this.web || serial !== this.serial || signal.isCancelled()) throw new Error('Revoked');
    const found: WebCitation[] = [];
    for (const h of hits.slice(0, 20)) {
      if (!h || !safePage(this.origin, h.url) || typeof h.title !== 'string' || typeof h.excerpt !== 'string' ||
        found.some((p: WebCitation) => p.url === h.url)) continue;
      const row: WebCitation = { ref: 'W' + (++this.serial), title: h.title.slice(0, 96), url: h.url, excerpt: h.excerpt.replace(/\s+/g, ' ').slice(0, 138) };
      this.pages.push(row);
      found.push(row);
      if (found.length >= 5) break;
    }
    this.pages = this.pages.slice(-24);
    return JSON.parse(JSON.stringify(found)) as WebCitation[];
  }

  async read(ref: string, signal: Cancellation): Promise<string> {
    const web = this.web;
    const page = this.pages.find((p: WebCitation) => p.ref === ref);
    if (!web || !page || signal.isCancelled()) throw new Error('Unknown citation');
    const result = await web.read(page.url, signal);
    if (this.web !== web || !this.pages.includes(page) || signal.isCancelled()) throw new Error('Revoked');
    return '[' + page.ref + '] ' + page.url + '\n' + result.replace(/[\u0000-\u0008\u000e-\u001f]/g, '').slice(0, 7600);
  }
}

interface SearchPage { results: LearnHit[]; }
interface LearnHit { title: string; content: string; contentUrl: string; }

/** 复用 Microsoft Learn 的搜索和正文读取契约。仅从已连接的官方服务读取公开链接。 */
export class LearnWeb implements WebProvider {
  readonly origin: string = 'https://learn.microsoft.com';
  readonly alias: string;
  private links: AgentLinks;
  private generation: number;
  constructor(links: AgentLinks, alias: string) {
    const info = links.list().find((s: ServiceInfo) => s.alias === alias);
    if (!info || info.url !== this.origin + '/api/mcp' ||
      !['microsoft_docs_search','microsoft_docs_fetch'].every((n: string) => info.tools.some((t: ToolSpec) => t.name === n))) {
      throw new Error('Learn unavailable');
    }
    this.links = links;
    this.alias = alias;
    this.generation = info.generation;
  }

  async search(query: string, signal: Cancellation): Promise<WebCitation[]> {
    const result = await this.links.call(this.alias, this.generation, 'microsoft_docs_search', JSON.stringify({ query }), signal);
    const hits: WebCitation[] = [];
    try {
      const data = JSON.parse(result) as SearchPage;
      const entries = Array.isArray(data) ? data as LearnHit[] : data.results;
      if (Array.isArray(entries)) {
        for (const e of entries) hits.push({ title: e.title, excerpt: e.content, url: e.contentUrl, ref: '' });
      }
    } catch (e) { /* 一些服务逐条发送文本或 Markdown */ }
    if (!hits.length) {
      for (const line of result.split('\n')) {
        const url = line.match(/https:\/\/learn\.microsoft\.com\/[^\s"<>\])]+/);
        if (url) hits.push({ title: line.split(url[0])[0].replace(/[\[\](#*]/g, '').trim().slice(-96) || url[0].split('/').pop() || 'Learn',
          excerpt: '', url: url[0], ref: '' });
      }
    }
    return hits;
  }

  read(url: string, signal: Cancellation): Promise<string> {
    if (!safePage(this.origin, url)) throw new Error('Invalid Learn link');
    return this.links.call(this.alias, this.generation, 'microsoft_docs_fetch', JSON.stringify({ url }), signal);
  }
}
