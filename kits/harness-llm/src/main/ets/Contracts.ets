export interface ToolSpec {
  name: string;
  description: string;
  /** JSON Schema 文本。宿主工具仍须独立校验实际入参。 */
  parameters: string;
}

export interface ToolCall {
  id: string;
  name: string;
  arguments: string;
  /** 仅随本轮的函数调用回传，不用于日志和展示。 */
  signature?: string;
}

export interface Message {
  /** 仅当前请求，PNG 或 JPEG 的 base64 data URL，不进入历史。 */
  image?: string;
  role: string;
  content: string;
  calls?: ToolCall[];
  callId?: string;
}

export interface ModelRequest {
  messages: Message[];
  tools: ToolSpec[];
}

export interface ModelReply {
  /** 服务端返回的该次请求总用量，缺失时不估算。 */
  totalTokens?: number;
  text: string;
  calls: ToolCall[];
}

export interface Cancellation {
  isCancelled(): boolean;
  onCancel(stop: () => void): () => void;
}

export interface Provider {
  forTurn?(): Provider;
  stream(request: ModelRequest, delta: (text: string) => void, signal: Cancellation): Promise<ModelReply>;
}

export type Protocol = 'openai-completions' | 'openai-responses' | 'anthropic-messages' | 'google-generative-ai';

export interface ModelCapabilities {
  /** 宿主对当前端点、协议和模型的验证结果。图片支持不授予工具权限。 */
  imageInput?: boolean;
  toolCalling: boolean;
  contextWindow?: number;
  maxOutputTokens?: number;
}

export interface ServiceConfig {
  provider: string;
  protocol?: Protocol;
  baseURL?: string;
  credential?: () => Promise<string>;
}

export interface ModelChoice {
  provider: string;
  model: string;
  toolCalling: boolean;
  selected: boolean;
}

export interface ModelConfig extends ServiceConfig {
  model: string;
  capabilities?: ModelCapabilities;
  /** 仅同一服务商、同一协议的备用模型。 */
  fallbackModel?: string;
}

export interface Endpoint {
  provider: string;
  baseURL: string;
  protocol: Protocol;
}

export interface WireRequest {
  url: string;
  protocol: Protocol;
  method: string;
  body: string;
}

export interface StreamTransport {
  send(request: WireRequest, receive: (chunk: Uint8Array) => void, signal: Cancellation): Promise<void>;
}

export interface ProtocolStream {
  encode(model: string, request: ModelRequest, limit: number): string;
  accept(data: string): void;
  result(): ModelReply;
}
