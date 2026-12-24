import { util } from '@kit.ArkTS';
import { ModelReply, ProtocolStream, ToolCall } from './Contracts';

/** 先按 UTF-8 解码，再按 SSE 空行分帧。一个回调可能只包含半个汉字。 */
export class EventStream {
  private decoder = util.TextDecoder.create('utf-8', { fatal: true });
  private buffer: string = '';
  private data: string[] = [];
  private bytes: number = 0;
  private target: ProtocolStream;

  constructor(target: ProtocolStream) { this.target = target; }

  receive(bytes: Uint8Array): void {
    this.bytes += bytes.length;
    if (this.bytes > 1048576) throw new Error('Response limit');
    this.lines(this.decoder.decodeToString(bytes, { stream: true }));
  }

  private lines(text: string): void {
    this.buffer += text;
    let end = this.buffer.indexOf('\n');
    while (end >= 0) {
      const line = this.buffer.slice(0, end).replace(/\r$/, '');
      this.buffer = this.buffer.slice(end + 1);
      if (line.startsWith('data:')) this.data.push(line.slice(5).trimStart());
      if (line.length === 0 && this.data.length) {
        const data = this.data.join('\n');
        this.data = [];
        this.target.accept(data);
      }
      end = this.buffer.indexOf('\n');
    }
  }

  finish(): ModelReply {
    this.lines(this.decoder.decodeToString(new Uint8Array(0)) + '\n\n');
    const result = this.target.result();
    if (result.text.length > 65536 || result.calls.length > 32) throw new Error('Output limit');
    const ids = new Set<string>();
    for (const call of result.calls) {
      if (typeof call.id !== 'string' || !call.id || call.id.length > 256 || ids.has(call.id) ||
        !/^[\w-]{1,64}$/.test(call.name) || typeof call.arguments !== 'string' || call.arguments.length > 16384) {
        throw new Error('Invalid tool call');
      }
      ids.add(call.id);
      const args = JSON.parse(call.arguments) as Object;
      if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error('Expected object');
    }
    return result;
  }
}

export class Output {
  totalTokens?: number;
  text: string = '';
  calls: ToolCall[] = [];
  private delta: (text: string) => void;
  constructor(delta: (text: string) => void) { this.delta = delta; }
  append(text: string): void {
    if (typeof text !== 'string' || text.length + this.text.length > 65536) throw new Error('Text limit');
    this.text += text;
    if (text) this.delta(text);
  }
  reply(): ModelReply {
    const reply: ModelReply = { text: this.text, calls: this.calls };
    if (this.totalTokens !== undefined) reply.totalTokens = this.totalTokens;
    return reply;
  }
}
