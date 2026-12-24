import { EventEmitter } from 'node:events';
import type { Readable, Writable } from 'node:stream';

export interface Fact { seq: number; turn: string; kind: string; text: string; operation: string }
export interface Approval {
  sessionId: string;
  toolCall: { toolCallId: string; title: string; rawInput: unknown };
}
export interface ClientOptions { approve?: (request: Approval) => boolean | Promise<boolean> }
export interface Control { control: boolean; head: number }
export interface Hello {
  protocolVersion: 1;
  agentCapabilities: { loadSession: boolean };
  _meta: { hcompass: { version: number; shared: boolean; cursor: boolean; exclusiveControl: boolean;
    history: string; events: boolean; terminal: boolean; files: boolean; externalMcp: boolean } };
}
export class AgentClient extends EventEmitter {
  static connect(endpoint: string, options?: ClientOptions): Promise<AgentClient>;
  constructor(input: Readable, output: Writable, options?: ClientOptions);
  readonly hello?: Hello;
  readonly closed: boolean;
  initialize(): Promise<Hello>;
  create(cwd?: string): Promise<string>;
  load(sessionId: string,cwd?: string): Promise<{ _meta: { hcompass: Control } }>;
  claim(sessionId: string): Promise<{control: true}>;
  status(sessionId: string): Promise<{busy: boolean; seq: number; turn?: string; control: boolean}>;
  subscribe(sessionId: string, enabled?: boolean): Promise<{head: number}>;
  events(sessionId: string, after?: number): Promise<{events: Fact[]; next: number; head: number}>;
  follow(sessionId: string, after: number, receive: (event: Fact) => void): Promise<() => void>;
  prompt(sessionId: string, text: string): Promise<{stopReason: 'end_turn' | 'cancelled' | 'max_turn_requests'}>;
  cancel(sessionId: string): void;
  close(): void;
}
