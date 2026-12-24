import { ModelReply, ModelRequest, ProtocolStream, ToolCall } from './Contracts';
import { Output } from './EventStream';

interface ImagePart { type: string; text?: string; image_url?: string; }
interface Input {
  role?: string;
  content?: string | ImagePart[];
  type?: string;
  name?: string;
  call_id?: string;
  arguments?: string;
  output?: string;
}
interface FunctionSchema {
  type: string;
  name: string;
  description: string;
  parameters: Object;
  strict: boolean;
}
interface RequestBody {
  model: string;
  stream: boolean;
  store: boolean;
  max_output_tokens?: number;
  input: Input[];
  tools?: FunctionSchema[];
}
interface Usage { total_tokens?: number; }
interface Result {
  usage?: Usage;
  status: string;
}
interface ResponseEvent {
  type: string;
  output_index: number;
  item?: Input;
  delta?: string;
  arguments?: string;
  response?: Result;
}

export class Responses implements ProtocolStream {
  private out: Output;
  private done: boolean = false;
  private active: Map<number, ToolCall> = new Map();
  constructor(delta: (text: string) => void) { this.out = new Output(delta); }

  encode(model: string, request: ModelRequest, limit: number): string {
    const input: Input[] = [];
    for (const msg of request.messages) {
      if (msg.role === 'tool') {
        input.push({ type: 'function_call_output', call_id: msg.callId, output: msg.content });
      } else {
        if (msg.image && msg.role === 'user') {
          const parts: ImagePart[] = [{ type: 'input_text', text: msg.content }, { type: 'input_image', image_url: msg.image }];
          input.push({ role: 'user', content: parts });
        } else if (msg.content) input.push({ role: msg.role, content: msg.content });
        if (msg.calls) {
          for (const c of msg.calls) {
            input.push({ type: 'function_call', call_id: c.id, name: c.name, arguments: c.arguments });
          }
        }
      }
    }
    const payload: RequestBody = { model, stream: true, store: false, input };
    if (limit) payload.max_output_tokens = limit;
    if (request.tools.length) {
      const tools: FunctionSchema[] = [];
      for (const t of request.tools) {
        tools.push({ type: 'function', name: t.name, description: t.description,
          parameters: JSON.parse(t.parameters) as Object, strict: false });
      }
      payload.tools = tools;
    }
    return JSON.stringify(payload);
  }

  accept(data: string): void {
    if (data === '[DONE]' && this.done) return;
    if (this.done) throw new Error('Trailing event');
    const e = JSON.parse(data) as ResponseEvent;
    const index = e.output_index;
    const item = e.item;
    if (e.type === 'error' || e.type === 'response.failed' || e.type === 'response.incomplete') {
      throw new Error('Response failed');
    }
    if (e.type === 'response.output_text.delta') this.out.append(e.delta ?? '');
    if (e.type === 'response.output_item.added' && item?.type === 'function_call') {
      if (!Number.isInteger(index) || this.active.has(index)) throw new Error('Duplicate call');
      const call: ToolCall = { id: item.call_id ?? '', name: item.name ?? '', arguments: item.arguments ?? '' };
      this.active.set(index, call);
      this.out.calls.push(call);
    }
    if (e.type === 'response.function_call_arguments.delta' || e.type === 'response.function_call_arguments.done') {
      const call = this.active.get(index);
      if (!call) throw new Error('Orphan arguments');
      if (e.type.endsWith('.delta')) call.arguments += e.delta ?? '';
      else if (e.arguments !== undefined) {
        if (call.arguments && e.arguments !== call.arguments) throw new Error('Arguments changed');
        call.arguments = e.arguments;
      }
    }
    if (e.type === 'response.output_item.done' && item?.type === 'function_call') {
      const call = this.active.get(index);
      if (!call || item.call_id !== call.id || item.name !== call.name ||
        (call.arguments && item.arguments !== call.arguments)) throw new Error('Call changed');
      call.arguments = item.arguments ?? '';
      this.active.delete(index);
    }
    if (e.type === 'response.completed') {
      this.out.totalTokens = e.response?.usage?.total_tokens;
      if (e.response?.status !== 'completed' || this.active.size) throw new Error('Incomplete response');
      this.done = true;
    }
  }

  result(): ModelReply {
    if (!this.done) throw new Error('Incomplete response');
    return this.out.reply();
  }
}
