import { ModelReply, ModelRequest, ProtocolStream, ToolCall } from './Contracts';
import { Output } from './EventStream';

interface FunctionCall {
  name: string;
  id?: string;
  args: Object;
}
interface Reply {
  result: string;
}
interface FunctionResponse {
  name: string;
  id?: string;
  response: Reply;
}
interface ImageDataPart { mimeType: string; data: string; }
interface Part {
  inlineData?: ImageDataPart;
  text?: string;
  thought?: boolean;
  thoughtSignature?: string;
  functionCall?: FunctionCall;
  functionResponse?: FunctionResponse;
}
interface Content {
  role?: string;
  parts: Part[];
}
interface Declaration {
  name: string;
  description: string;
  parametersJsonSchema: Object;
}
interface Declarations {
  functionDeclarations: Declaration[];
}
interface GenerationConfig {
  maxOutputTokens: number;
}
interface Body {
  generationConfig?: GenerationConfig;
  contents: Content[];
  systemInstruction?: Content;
  tools?: Declarations[];
}
interface Candidate {
  content?: Content;
  finishReason?: string;
}
interface Usage { totalTokenCount?: number; }
interface Chunk {
  usageMetadata?: Usage;
  candidates?: Candidate[];
  error?: Object;
  promptFeedback?: Object;
}

export class Gemini implements ProtocolStream {
  private out: Output;
  private done: boolean = false;
  private prefix: string = '';
  constructor(delta: (text: string) => void) { this.out = new Output(delta); }

  encode(model: string, request: ModelRequest, limit: number): string {
    const contents: Content[] = [];
    const system: Part[] = [];
    const names = new Map<string, string>();
    this.prefix = 'gemini-local-' + request.messages.length + '-';
    for (const m of request.messages) {
      if (m.role === 'system') {
        system.push({ text: m.content });
        continue;
      }
      const role = m.role === 'assistant' ? 'model' : 'user';
      if (!contents.length || contents[contents.length - 1].role !== role) contents.push({ role, parts: [] });
      const parts = contents[contents.length - 1].parts;
      if (m.role === 'tool') {
        const name = names.get(m.callId ?? '');
        if (!name) throw new Error('Missing tool name');
        const response: FunctionResponse = { name, response: { result: m.content } };
        if (!m.callId?.startsWith('gemini-local-')) response.id = m.callId;
        parts.push({ functionResponse: response });
      } else if (m.content) parts.push({ text: m.content });
      if (m.image && m.role === 'user') {
        parts.push({ inlineData: { mimeType: m.image.split(';')[0].slice(5), data: m.image.split(',')[1] } });
      }
      if (m.calls) {
        for (const c of m.calls) {
          names.set(c.id, c.name);
          const fn: FunctionCall = { name: c.name, args: JSON.parse(c.arguments) as Object };
          if (!c.id.startsWith('gemini-local-')) fn.id = c.id;
          parts.push({ functionCall: fn, thoughtSignature: c.signature });
        }
      }
    }
    const payload: Body = { contents };
    if (limit) payload.generationConfig = { maxOutputTokens: limit };
    if (system.length) payload.systemInstruction = { parts: system };
    if (request.tools.length) {
      const functions: Declaration[] = [];
      for (const spec of request.tools) {
        functions.push({ name: spec.name, description: spec.description,
          parametersJsonSchema: JSON.parse(spec.parameters) as Object });
      }
      payload.tools = [{ functionDeclarations: functions }];
    }
    return JSON.stringify(payload);
  }

  accept(data: string): void {
    const chunk = JSON.parse(data) as Chunk;
    if (chunk.usageMetadata) this.out.totalTokens = chunk.usageMetadata.totalTokenCount;
    if (chunk.error || chunk.promptFeedback && !chunk.candidates?.length) throw new Error('Gemini rejected request');
    if (!chunk.candidates?.length) return;
    if (this.done || chunk.candidates.length !== 1) throw new Error('Unexpected candidate');
    const candidate = chunk.candidates[0];
    const parts = candidate.content?.parts ?? [];
    for (const p of parts) {
      if (p.thought) continue;
      if (p.text) this.out.append(p.text);
      const fn = p.functionCall;
      if (fn) {
        const call: ToolCall = { id: fn.id ?? this.prefix + this.out.calls.length, name: fn.name,
          arguments: JSON.stringify(fn.args), signature: p.thoughtSignature };
        this.out.calls.push(call);
      }
    }
    if (candidate.finishReason && candidate.finishReason !== 'STOP') throw new Error('Incomplete candidate');
    this.done = candidate.finishReason === 'STOP';
  }

  result(): ModelReply {
    if (!this.done) throw new Error('Missing STOP');
    return this.out.reply();
  }
}
