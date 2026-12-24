import { ModelReply, ModelRequest, ProtocolStream, ToolCall } from './Contracts';
import { Output } from './EventStream';

interface ImageSource { type: string; media_type: string; data: string; }
interface Block {
  source?: ImageSource;
  type: string;
  text?: string;
  id?: string;
  name?: string;
  input?: Object;
  tool_use_id?: string;
  content?: string;
}
interface ChatMessage {
  role: string;
  content: Block[];
}
interface Definition {
  name: string;
  description: string;
  input_schema: Object;
}
interface Body {
  model: string;
  stream: boolean;
  max_tokens: number;
  system?: string;
  messages: ChatMessage[];
  tools?: Definition[];
}
interface Change {
  type?: string;
  text?: string;
  partial_json?: string;
  stop_reason?: string;
}
interface Usage { input_tokens?: number; output_tokens?: number; cache_read_input_tokens?: number; cache_creation_input_tokens?: number; }
interface Start { usage?: Usage; }
interface Event {
  message?: Start;
  usage?: Usage;
  type: string;
  index: number;
  content_block?: Block;
  delta?: Change;
}

export class Anthropic implements ProtocolStream {
  private out: Output;
  private inputTokens?: number;
  private finish: string = '';
  private done: boolean = false;
  private blocks: Map<number, Block> = new Map();
  private args: Map<number, string> = new Map();
  constructor(delta: (text: string) => void) { this.out = new Output(delta); }

  encode(model: string, request: ModelRequest, limit: number): string {
    const messages: ChatMessage[] = [];
    const system: string[] = [];
    for (const m of request.messages) {
      if (m.role === 'system') {
        system.push(m.content);
        continue;
      }
      const role = m.role === 'assistant' ? 'assistant' : 'user';
      if (!messages.length || messages[messages.length - 1].role !== role) messages.push({ role, content: [] });
      const content = messages[messages.length - 1].content;
      if (m.role === 'tool') content.push({ type: 'tool_result', tool_use_id: m.callId, content: m.content });
      else if (m.content) content.push({ type: 'text', text: m.content });
      if (m.image && m.role === 'user') {
        content.push({ type: 'image', source: { type: 'base64', media_type: m.image.split(';')[0].slice(5),
          data: m.image.split(',')[1] } });
      }
      if (m.calls) {
        for (const c of m.calls) {
          content.push({ type: 'tool_use', id: c.id, name: c.name, input: JSON.parse(c.arguments) as Object });
        }
      }
    }
    const body: Body = { model, stream: true, messages, max_tokens: limit || 4096 };
    if (system.length) body.system = system.join('\n');
    if (request.tools.length) {
      const tools: Definition[] = [];
      for (const t of request.tools) {
        tools.push({ name: t.name, description: t.description, input_schema: JSON.parse(t.parameters) as Object });
      }
      body.tools = tools;
    }
    return JSON.stringify(body);
  }

  accept(data: string): void {
    const e = JSON.parse(data) as Event;
    const usage = e.message?.usage;
    if (e.type === 'message_start' && usage?.input_tokens !== undefined) {
      this.inputTokens = usage.input_tokens + (usage.cache_read_input_tokens ?? 0) + (usage.cache_creation_input_tokens ?? 0);
    }
    if (e.type === 'message_delta' && this.inputTokens !== undefined && e.usage?.output_tokens !== undefined) {
      this.out.totalTokens = this.inputTokens + e.usage.output_tokens;
    }
    if (this.done || e.type === 'error') throw new Error('Invalid message stream');
    const i = e.index;
    if (e.type === 'content_block_start') {
      if (!e.content_block || this.blocks.has(i) || !Number.isInteger(i)) throw new Error('Invalid block');
      this.blocks.set(i, e.content_block);
      if (e.content_block.type === 'text' && e.content_block.text) this.out.append(e.content_block.text);
    } else if (e.type === 'content_block_delta') {
      const block = this.blocks.get(i);
      if (!block) throw new Error('Missing block');
      if (e.delta?.type === 'text_delta' && block.type === 'text') this.out.append(e.delta.text ?? '');
      if (e.delta?.type === 'input_json_delta') {
        if (block.type !== 'tool_use') throw new Error('Unexpected arguments');
        this.args.set(i, (this.args.get(i) ?? '') + (e.delta.partial_json ?? ''));
      }
    } else if (e.type === 'content_block_stop') {
      const block = this.blocks.get(i);
      if (!block) throw new Error('Missing block');
      if (block.type === 'tool_use') {
        const call: ToolCall = { id: block.id ?? '', name: block.name ?? '',
          arguments: this.args.get(i) ?? JSON.stringify(block.input) };
        this.out.calls.push(call);
      }
      this.blocks.delete(i);
      this.args.delete(i);
    } else if (e.type === 'message_delta') {
      this.finish = e.delta?.stop_reason ?? '';
    } else if (e.type === 'message_stop') {
      this.done = true;
    }
  }

  result(): ModelReply {
    if (!this.done || this.blocks.size || this.finish !== (this.out.calls.length ? 'tool_use' : 'end_turn')) {
      throw new Error('Incomplete message');
    }
    return this.out.reply();
  }
}
