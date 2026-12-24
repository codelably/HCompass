import { Cancellation, Message, ToolSpec } from '@codelably/harness-llm';
export type { Cancellation, Message, ModelReply, ModelRequest, Provider, ToolCall, ToolSpec } from '@codelably/harness-llm';

export interface SessionId {
  account: string;
  workspace: string;
  session: string;
}

export interface Invocation {
  reportTokens?: (count: number) => void;
  session: SessionId;
  turn: string;
  callId: string;
  /** 按账户、工作区、会话、请求和调用分区，业务端应施加唯一约束。 */
  operation: string;
  signal: Cancellation;
}

export type PermissionPreset = 'ask' | 'readOnly' | 'sessionRead';

export interface SessionPermissions {
  preset: PermissionPreset;
  /** 仅列出获得会话级免审的只读工具。 */
  grants: string[];
}

export interface TurnTask {
  run(input: string, budget?: TextBudget): Promise<TurnResult>;
  observe(observer: Observer): () => void;
  cancel(): boolean;
  events(after?: number): Fact[];
  /** 必须在会话空闲时调用。只恢复日志，不自动重新发起请求。 */
  recover(): TaskRecovery;
  reconcile(operation: string, applied: boolean): void;
}

export interface TaskRecovery {
  status: string;
  pending: Fact[];
}

export interface AgentScope {
  key: string;
  allows(name: string, optional: boolean): boolean;
  instruction(): string;
  received(instruction: string): void;
}

export interface Tool {
  optional?: boolean;
  /** 由可信宿主声明，无写入、委派、远程调用等副作用。默认不具备只读资格。 */
  readOnly?: boolean;
  /** 状态轮询不计入连续重复提醒。 */
  polling?: boolean;
  spec: ToolSpec;
  version: string;
  target: string;
  /** 远端目标由宿主确定，授权前后复核同一目标。 */
  approvalTarget?(session: SessionId, input: string): string;
  /** 校验类型、长度、目标等，返回规范化 JSON。非法输入直接抛错。 */
  prepare(input: string): string;
  /** 只返回允许发给模型的摘要。 */
  invoke(input: string, context: Invocation): Promise<string>;
}

export interface Ticket {
  session: SessionId;
  turn: string;
  callId: string;
  plugin: string;
  generation: number;
  version: string;
  tool: string;
  target: string;
  input: string;
  expiresAt: number;
}

export interface Decision {
  allow: boolean;
  /** 若返回不同内容，重新校验并签发新的审批。 */
  edit?: string;
}

export interface Policy {
  permitted(ticket: Ticket): boolean;
  review(ticket: Ticket, signal: Cancellation): Promise<Decision>;
}

export interface Fact {
  /** 事件写入时的本地毫秒时间，旧日志可能没有此字段。 */
  occurredAt?: number;
  schema: number;
  seq: number;
  turn: string;
  kind: string;
  text: string;
  operation: string;
}

export interface SessionStore {
  readAfter(key: string, seq: number): Fact[];
  /** 当前尾序号必须等于 expected。冲突或写入失败时抛错。 */
  append(key: string, expected: number, event: Fact): void;
}

export interface TurnResult {
  turn: string;
  status: string;
  text: string;
}

export interface Observer {
  fact(event: Fact): void;
  delta(turn: string, text: string): void;
}

export interface RecoveryPolicy {
  /** 每轮所有模型步骤共享的额外重试次数，0 至 4。 */
  retries?: number;
  delayMs?: number;
  retryStatuses?: number[];
  /** 仅在明确超限时缩短旧历史一次。 */
  recoverContext?: boolean;
  /** 仅计实际执行，不含人工审批。 */
  toolTimeoutMs?: number;
  /** 单一工具连续重复时提醒，长度 2 至 4 的重复调用序列达到此次数时停止。0 关闭。 */
  repeatThreshold?: number;
}

export interface Limits {
  recovery?: RecoveryPolicy;
  /** 已完成轮次的文本预算，单位为 UTF-16 码元。 */
  historyChars?: number;
  historyTokens?: number;
  steps: number;
  calls: number;
  timeoutMs: number;
  parallel: number;
}


/** 只约束普通文本首个请求，未指定上限时沿用原历史窗口。 */
export interface TextBudget {
  maxTokens?: number;
  omitHistory?: boolean;
  omitTools?: boolean;
  expectedSeq?: number;
}

export interface HistorySource {
  question: number;
  answer: number;
  summary: boolean;
  excerpt: boolean;
}

export interface TextPreview {
  seq: number;
  messages: Message[];
  sources: HistorySource[];
  omitted: number;
  tools: string[];
  toolTokens: number;
  historyTokens: number;
  inputTokens: number;
  total: number;
  fits: boolean;
}

export interface SessionSnapshot {
  seq: number;
  history: Message[];
  compactedTurns?: number;
  estimatedHistoryTokens?: number;
  pending: Fact[];
  last?: Fact;
}
