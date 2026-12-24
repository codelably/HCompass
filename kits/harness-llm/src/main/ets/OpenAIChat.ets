import { ModelReply, ModelRequest, ProtocolStream, ToolCall } from './Contracts';

interface FunctionPart {
  name?: string;
  arguments?: string;
}

interface CallPart {
  index?: number;
  id?: string;
  type?: string;
  function?: FunctionPart;
}

interface Delta {
  content?: string;
  tool_calls?: CallPart[];
}

interface Choice {
  delta: Delta;
  finish_reason?: string;
}

interface Usage { total_tokens?: number; }
interface Chunk {
  usage?: Usage;
  choices: Choice[];
  error?: Object;
}

interface ImageURL { url: string; }
interface MultiPart { type: string; text?: string; image_url?: ImageURL; }
interface WireMessage {
  role: string;
  content: string | MultiPart[];
  tool_calls?: CallPart[];
  tool_call_id?: string;
}

interface FunctionSpec {
  name: string;
  description: string;
  parameters: Object;
}

interface WireTool {
  type: string;
  function: FunctionSpec;
}

interface Thinking {
  type: string;
}

interface StreamOptions { include_usage: boolean; }
interface Payload {
  stream_options?: StreamOptions;
  model: string;
  stream: boolean;
  thinking?: Thinking;
  max_tokens?: number;
  messages: WireMessage[];
  tools?: WireTool[];
}

function payloadFor(model: string, request: ModelRequest, deepseek: boolean, limit: number): string {
  const messages: WireMessage[] = [];
  for (const item of request.messages) {
    const msg: WireMessage = { role: item.role, content: item.content };
    if (item.image && item.role === 'user') {
      const parts: MultiPart[] = [{ type: 'text', text: item.content }, { type: 'image_url', image_url: { url: item.image } }];
      msg.content = parts;
    }
    if (item.calls) {
      const calls: CallPart[] = [];
      for (const call of item.calls) {
        calls.push({ id: call.id, type: 'function', function: { name: call.name, arguments: call.arguments } });
      }
      msg.tool_calls = calls;
    }
    if (item.callId) msg.tool_call_id = item.callId;
    messages.push(msg);
  }
  const payload: Payload = { model, messages, stream: true };
  if (limit) payload.max_tokens = limit;
  if (deepseek) {
    payload.thinking = { type: 'disabled' };
    payload.stream_options = { include_usage: true };
  }
  if (request.tools.length > 0) {
    const tools: WireTool[] = [];
    for (const spec of request.tools) {
      tools.push({ type: 'function', function: { name: spec.name, description: spec.description,
        parameters: JSON.parse(spec.parameters) as Object } });
    }
    payload.tools = tools;
  }
  return JSON.stringify(payload);
}

export class OpenAIChat implements ProtocolStream {
  private totalTokens?: number;
  private deepseek: boolean;
  private finish: string = '';
  private done: boolean = false;
  private text: string = '';
  private calls: Map<number, ToolCall> = new Map();
  private delta: (text: string) => void;

  constructor(delta: (text: string) => void, deepseek: boolean) {
    this.delta = delta;
    this.deepseek = deepseek;
  }
  encode(model: string, request: ModelRequest, limit: number): string {
    return payloadFor(model, request, this.deepseek, limit);
  }

  accept(data: string): void {
    if (this.done) throw new Error('Unexpected trailing data');
    if (data === '[DONE]') {
      this.done = true;
      return;
    }
    const chunk = JSON.parse(data) as Chunk;
    if (chunk.error || !Array.isArray(chunk.choices)) throw new Error('Invalid response');
    if (chunk.usage?.total_tokens !== undefined) this.totalTokens = chunk.usage.total_tokens;
    if (!chunk.choices.length) return;
    if (this.finish || chunk.choices.length !== 1) throw new Error('Unexpected choice');
    const choice = chunk.choices[0];
    const part = choice.delta;
    if (part.content) {
      if (typeof part.content !== 'string') throw new Error('Invalid delta');
      this.text += part.content;
      if (this.text.length > 65536) throw new Error('Text limit');
      this.delta(part.content);
    }
    if (part.tool_calls) {
      for (const fragment of part.tool_calls) {
        const index = fragment.index;
        if (index === undefined || !Number.isInteger(index) || index < 0 || index >= 32) throw new Error('Invalid index');
        const call: ToolCall = this.calls.get(index) ?? { id: '', name: '', arguments: '' };
        if (fragment.id) {
          if (call.id && call.id !== fragment.id) throw new Error('Call ID changed');
          call.id = fragment.id;
        }
        call.name += fragment.function?.name ?? '';
        call.arguments += fragment.function?.arguments ?? '';
        if (call.arguments.length > 16384 || call.name.length > 64) throw new Error('Call limit');
        this.calls.set(index, call);
      }
    }
    if (choice.finish_reason) this.finish = choice.finish_reason;
  }

  result(): ModelReply {
    if (!this.done || this.finish !== (this.calls.size ? 'tool_calls' : 'stop')) throw new Error('Incomplete response');
    const calls: ToolCall[] = [];
    for (let i = 0; i < this.calls.size; i++) {
      const call = this.calls.get(i);
      if (!call || !call.name || !call.id) throw new Error('Incomplete call');
      JSON.parse(call.arguments);
      calls.push(call);
    }
    const reply: ModelReply = { text: this.text, calls };
    if (this.totalTokens !== undefined) reply.totalTokens = this.totalTokens;
    return reply;
  }
}
