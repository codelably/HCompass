import { Cancellation, Decision, Harness, MemoryStore, ModelReply, ModelRequest, Policy, Provider, SessionId } from '@codelably/harness';

export const NOTES_SKILL: string = 'notes.outline';

interface TextPart { kind: string; text: string; }
interface Metadata { skillId: string; }
interface Message { kind: string; role: string; messageId: string; parts: TextPart[]; metadata: Metadata; }
interface Params { message?: Message; id?: string; }
interface Rpc { jsonrpc: string; id: string; method: string; params: Params; }
interface Status { state: string; }
interface Artifact { artifactId: string; parts: TextPart[]; }
interface Task { kind: string; id: string; contextId: string; status: Status; artifacts?: Artifact[]; }
interface RpcError { code: number; message: string; }
interface Reply { jsonrpc: string; id: string | null; result?: Task; error?: RpcError; }
interface Job { input: string; task: Task; session: SessionId; }

function error(id: string | null, code: number, message: string): string {
  const reply: Reply = { jsonrpc: '2.0', id, error: { code, message } };
  return JSON.stringify(reply);
}

function exact(value: Object, keys: string[]): boolean {
  return !!value && typeof value === 'object' && !Array.isArray(value) && Object.keys(value).length === keys.length &&
    Object.keys(value).every((key: string) => keys.includes(key));
}

function validId(value: string): boolean {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(value);
}

class NoTools implements Policy {
  permitted(): boolean { return false; }
  async review(): Promise<Decision> { return { allow: false }; }
}

/** 系统入口只有本地文本整理，不读取工作台历史，不使用在线模型或工具。 */
class Outline implements Provider {
  async stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply> {
    if (signal.isCancelled()) throw new Error('Cancelled');
    const text = request.messages[0].content;
    const lines = text.split(/[；;。\r\n]/).map((s: string) => s.trim()).filter((s: string) => s.length > 0);
    const answer = Array.from(new Set(lines)).map((line: string) => '• ' + line).join('\n');
    if (!answer) throw new Error('Empty outline');
    return { text: answer, calls: [] };
  }
}

/** 每个已授权连接独占一个运行时。只接受 A2A 0.3 JSON-RPC 的单文本子集。 */
export class NotesChannel {
  private available: () => boolean;
  private runtime: Harness;
  private jobs: Map<string, Job> = new Map();
  private closed: boolean = false;

  constructor(available: () => boolean, provider: Provider = new Outline(), timeoutMs: number = 10000) {
    this.available = available;
    this.runtime = new Harness(new MemoryStore(), provider, new NoTools(),
      { steps: 1, calls: 1, timeoutMs, parallel: 2 });
  }

  close(): void {
    this.closed = true;
    this.jobs.clear();
    this.runtime.close();
  }

  private async execute(job: Job): Promise<void> {
    try {
      const result = await this.runtime.submit(job.session, 'outline', job.input);
      if (this.closed || job.task.status.state !== 'working') return;
      if (!this.available()) { this.close(); return; }
      if (result.status !== 'completed') {
        job.task.status.state = result.status === 'cancelled' ? 'canceled' : 'failed';
        return;
      }
      job.task.artifacts = [{ artifactId: 'outline', parts: [{ kind: 'text', text: result.text }] }];
      job.task.status.state = 'completed';
    } catch (err) {
      if (job.task.status.state === 'working') job.task.status.state = 'failed';
    }
  }

  receive(raw: string): string {
    if (this.closed || !this.available()) {
      this.close();
      return error(null, -32001, 'Authorization required');
    }
    if (typeof raw !== 'string' || raw.length > 12288) return error(null, -32600, 'Invalid request');
    let request: Rpc;
    try { request = JSON.parse(raw) as Rpc; } catch (err) { return error(null, -32700, 'Parse error'); }
    if (!exact(request, ['jsonrpc','id','method','params']) || request.jsonrpc !== '2.0' || !validId(request.id)) {
      return error(null, -32600, 'Invalid request');
    }
    const id = request.id;
    const params = request.params;
    let job: Job | undefined;
    if (request.method === 'message/send') {
      const msg = params?.message;
      if (!exact(params, ['message']) || !msg || !exact(msg, ['kind','role','messageId','parts','metadata']) ||
        !validId(msg.messageId) || msg.kind !== 'message' || msg.role !== 'user' ||
        !exact(msg.metadata, ['skillId']) || msg.metadata.skillId !== NOTES_SKILL ||
        !Array.isArray(msg.parts) || msg.parts.length !== 1 || !exact(msg.parts[0], ['kind','text']) ||
        msg.parts[0].kind !== 'text' || typeof msg.parts[0].text !== 'string' ||
        !msg.parts[0].text.trim() || msg.parts[0].text.length > 4096) return error(id, -32602, 'Unsupported input');
      const input = msg.parts[0].text;
      const key = 'task-' + msg.messageId;
      job = this.jobs.get(key);
      if (job && job.input !== input) return error(id, -32602, 'Message ID conflict');
      if (!job) {
        if (this.jobs.size >= 16) return error(id, -32002, 'Session limit');
        job = { input, task: { kind: 'task', id: key, contextId: 'ctx-' + msg.messageId, status: { state: 'working' } },
          session: { account: 'local', workspace: 'agent', session: key } };
        this.jobs.set(key, job);
        this.execute(job);
      }
    } else if (request.method === 'tasks/get' || request.method === 'tasks/cancel') {
      if (!exact(params, ['id']) || typeof params.id !== 'string') return error(id, -32602, 'Invalid task');
      job = this.jobs.get(params.id);
      if (!job) return error(id, -32001, 'Task not found');
      if (request.method === 'tasks/cancel') {
        if (job.task.status.state !== 'working') return error(id, -32002, 'Task not cancelable');
        job.task.status.state = 'canceled';
        this.runtime.cancel(job.session);
      }
    } else return error(id, -32601, 'Method not found');
    const reply: Reply = { jsonrpc: '2.0', id, result: job.task };
    return JSON.stringify(reply);
  }
}
