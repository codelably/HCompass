import { DesktopGuide, DesktopFrame, DesktopTurn, DesktopOptions, DesktopSharing, ScreenPoint, PcTask, PcTaskTarget, PcTaskReview, ScreenTask, ScreenHost, ScreenReport, ClickPreview, ActionProposal, Disclosure, Control } from '@codelably/harness-computer';
import { ArtifactVersion, DeliveryReceipt, RdbVersionStorage, ProjectManifest, readProjectManifest, ProjectRule, projectRules, ruleBlock,
  SessionMatch, exportDialogue, visibleMessage } from '@codelably/harness';
import { SpaceDirectory, SpaceEntry, DialogueIndex, SessionEdge, stationBinding } from './Spaces';
import { TodoBoard, ProgressItem, TodoChange, progressItem, reviseTodos, missedTriggers } from '@codelably/harness';
import { AgentSession, AgentPlugin, AgentSpace, AgentState, AgentJob, AgentStorage, TeamCard, WebCitation, ServiceInfo, LearnWeb, OperatorClient, OperatorAction, Outbound } from '@codelably/harness';
import { agentLabels, recoveryText, TraceTurn, traceTurns } from './TraceModel';
import { MergeDraft, compactEdit, SourceWindow, ScopedEdit, sourceWindow } from './CodeScope';
import { BranchRun, BranchCandidate, candidateEdits, forkRepairs, RepairPreview, RepairSource, proposeRepair, reviewedEdits } from './Repair';
import { PlanLink, makeBrief, ProposedPlan, proposePlan } from './Planning';
import { StationRequest, validWorkstationArgs, workstationRecord } from './Workstation';
import { util } from '@kit.ArkTS';
import { recommendCards, MemoryBook, MemoryCard, suggestMemory } from './MemoryBook';
import { StationDelivery, DeliveryBase, BranchUpdate, RevisionInfo, changeIdOf, textDigest, parseChangeSet, compareChangeSet, ChangeEntry, ChangeSet } from './SessionTools';
import { ScheduledTask, ScheduleStore, inspectCopies } from './Schedule';
import { demoPatch, ProjectEdit, PatchRecord } from './Project';
import { ContextPreview, ProjectContext, memoryHit, ReferenceHit, ReferenceLibrary, referencePrompt } from './References';
import { StepModel, RevisionDraft, planEdit, mayAccept, familyId, forkGroup, treeOutput, pathTokens, pathCalls, RoleBinding, Roundtable, roundGroup, advanceRound, awaitingSummary, CopyGrant, linkable, replanStop, planCalls, planTokens, plannedGroup, priorText, budgetReached, delivery, planStatus, Evidence, FileVersion, createGroup, reviewTerms, gaps, reviewPlan, JobGroup, JobStep, JobStore, executeGroup, jobResult, progressText } from './Jobs';
import { DelegateTool, SourceLink, DocumentText, DocumentStore, FilePlugin, fileTools } from './SessionTools';
import { ModelMcpTool, PlanTool, WorkPolicy } from './Actions';
import { LineApproval, LineFix, LineInput, proposeLine, proposeLines } from './LineRepair';
import { AgentLanguage } from './AgentLanguage';
import type { StationProject, StationManifest } from './ProjectStation';
import { Invocation, RemoteTransport, McpClient, McpEndpoint, Ticket } from '@codelably/harness';
import { ModelRoute, ModelVault, routeKey } from './ModelVault';
import { LLM } from '@codelably/harness-llm';
import { createNativePlugins } from './NativeRegistry.generated';
import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { Cordis } from '@codelably/cordis';
import { ExtensionCheck, checkPlugin, checkService, checkStation, PluginProfile, RegistrySource, verifyIndex, fetchIndex, PluginRow, parseCatalog } from '@codelably/harness';
import { Cancellation, RequestSignal } from '@codelably/harness-llm';
import { LOCAL_CATALOG } from './PluginRegistry.generated';
import { SummaryPins } from './SummaryChecks';
import { SummaryPin, summaryWarningCount } from '@codelably/harness';
import { SummaryPart, SummaryVersion, SummaryInspection, TextBudget, TextPreview, estimateTextTokens, Observer, Fact, Harness, HarnessPlugin, Provider, RecoveryPolicy, PermissionPreset, RdbSessionStore, sessionKey, SessionId } from '@codelably/harness';
import { ChatLine, ChatState, SessionSummary } from '@codelably/harness-ui';
import { ApprovalGate, Batch, LocalDemo, statusText, toolText, WorkspaceTool } from './Workflow';

export interface SummaryView extends SummaryInspection {
  pins: SummaryPin[];
  session: string;
  key: string;
  route: string;
}

export interface TurnBudget extends TextBudget {
  omitGoal: boolean;
}

export interface BudgetReport {
  preview: TextPreview;
  draft: number;
  goal: number;
  citations: number[];
  length: number;
}

function reviewFinished(receipt: Evidence): number {
  const time = /^ended (.+)$/m.exec(receipt.detail);
  if (!time || !Number.isFinite(Date.parse(time[1]))) throw new Error('Invalid review time');
  return Date.parse(time[1]);
}

interface RepairPermit {
  id: string;
  session: string;
  route: string;
  operation: string;
  group: string;
  head: string;
  station: string;
  expires: number;
  files: string[];
  instruction: string;
}

class ChatObserver implements Observer {
  private receive: (value: Fact) => void;
  private chunk: (turn: string, text: string) => void;
  constructor(receive: (value: Fact) => void, chunk: (turn: string, text: string) => void) {
    this.receive = receive;
    this.chunk = chunk;
  }
  fact(event: Fact): void { this.receive(event); }
  delta(turn: string, text: string): void { this.chunk(turn, text); }
}

class Notebook {
  db: relationalStore.RdbStore;
  constructor(db: relationalStore.RdbStore) {
    this.db = db;
    try {
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_contexts (scope TEXT NOT NULL, id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_summary_pins (scope TEXT NOT NULL, id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_outputs (scope TEXT NOT NULL, id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_plans (operation TEXT PRIMARY KEY, scope TEXT NOT NULL, payload TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_agents (scope TEXT NOT NULL, route TEXT NOT NULL, revision INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(scope,route))');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_goals (scope TEXT PRIMARY KEY, route TEXT NOT NULL, body TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_station_requests (scope TEXT NOT NULL, endpoint TEXT NOT NULL,' +
        ' request TEXT NOT NULL, tool TEXT NOT NULL, PRIMARY KEY(scope, endpoint, request))');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_routes (scope TEXT PRIMARY KEY, route TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_plugin_versions (owner TEXT PRIMARY KEY, revision INTEGER NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_todo_board (scope TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_plugins (owner TEXT PRIMARY KEY, grants TEXT NOT NULL, snapshot TEXT NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_chat_order (scope TEXT PRIMARY KEY, position INTEGER NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_chat_layout (scope TEXT PRIMARY KEY, folder TEXT NOT NULL, pinned INTEGER NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_chats (scope TEXT PRIMARY KEY, owner TEXT NOT NULL,' +
        ' id TEXT NOT NULL, title TEXT NOT NULL, changed INTEGER NOT NULL)');
      db.executeSync('CREATE TABLE IF NOT EXISTS hh_tasks (operation TEXT PRIMARY KEY, scope TEXT NOT NULL,' +
        ' payload TEXT NOT NULL)');
    } catch (err) { throw new Error('Storage unavailable'); }
  }

  list(owner: string): SessionSummary[] {
    try {
      const rows = this.db.querySqlSync('SELECT c.id,c.title,coalesce(l.folder,\'\'),cast(coalesce(l.pinned,0) as text) FROM hh_chats c ' +
        'LEFT JOIN hh_chat_layout l ON l.scope=c.scope LEFT JOIN hh_chat_order o ON o.scope=c.scope WHERE c.owner=? ' +
        'ORDER BY o.position IS NULL DESC, o.position, c.changed DESC, c.id DESC', [owner]);
      const list: SessionSummary[] = [];
      try {
        while (rows.goToNextRow()) list.push({ id: rows.getString(0), title: rows.getString(1),
          folder: rows.getString(2), pinned: String(rows.getString(3)) === '1' });
      } finally { rows.close(); }
      return list;
    } catch (err) { throw new Error('Cannot list sessions'); }
  }

  organize(key: string, owner: string, title: string, folder: string, pin: boolean): void {
    this.db.beginTransaction();
    try {
      this.db.executeSync('UPDATE hh_chats SET title=? WHERE scope=? AND owner=?', [title, key, owner]);
      this.db.executeSync('DELETE FROM hh_chat_order WHERE scope=? AND EXISTS (SELECT 1 FROM hh_chat_layout ' +
        'WHERE scope=? AND (folder<>? OR pinned<>?))', [key, key, folder, pin ? 1 : 0]);
      this.db.executeSync('INSERT OR REPLACE INTO hh_chat_layout(scope,folder,pinned) VALUES(?,?,?)',
        [key, folder, pin ? 1 : 0]);
      this.db.commit();
    } catch (err) {
      this.db.rollBack();
      throw new Error('Cannot update session');
    }
  }



  goal(scope: string, route: string): string {
    const rows = this.db.querySqlSync('SELECT body FROM hh_goals WHERE scope=? AND route=?', [scope, route]);
    try { return rows.goToNextRow() ? rows.getString(0) : ''; } finally { rows.close(); }
  }

  route(scope: string): string {
    const rows = this.db.querySqlSync('SELECT route FROM hh_routes WHERE scope=?', [scope]);
    try { return rows.goToNextRow() ? rows.getString(0) : ''; } finally { rows.close(); }
  }

  bind(scope: string, route: string): void {
    this.db.executeSync('INSERT OR REPLACE INTO hh_routes VALUES(?,?)', [scope, route]);
  }

  touch(id: SessionId, owner: string, title: string): void {
    try {
      this.db.executeSync('INSERT OR REPLACE INTO hh_chats VALUES(?,?,?,?,?)',
        [sessionKey(id), owner, id.session, title, Date.now()]);
    } catch (err) { throw new Error('Cannot persist session'); }
  }

  // 原始回执只用于幂等和核对，人工整理独立保存，重放会话不能复活已删除的待办。
  board(key: string): TodoBoard {
    const rows = this.db.querySqlSync('SELECT payload FROM hh_todo_board WHERE scope=?', [key]);
    try { if (rows.goToNextRow()) return JSON.parse(rows.getString(0)) as TodoBoard; }
    finally { rows.close(); }
    const prior = this.db.querySqlSync('SELECT payload FROM hh_tasks WHERE scope=? ORDER BY rowid', [key]);
    const titles: string[] = [];
    try {
      while (prior.goToNextRow()) titles.push(...(JSON.parse(prior.getString(0)) as Batch).items);
    } finally { prior.close(); }
    return reviseTodos({ version: 0, items: [] }, titles, false).board;
  }

  private putBoard(key: string, board: TodoBoard): void {
    this.db.executeSync('INSERT OR REPLACE INTO hh_todo_board VALUES(?,?)', [key, JSON.stringify(board)]);
  }

  editBoard(key: string, base: TodoBoard, next: TodoBoard): void {
    this.db.beginTransaction();
    try {
      if (JSON.stringify(this.board(key)) !== JSON.stringify(base)) throw new Error('Stale board');
      this.putBoard(key, next);
      this.db.commit();
    } catch (e) { this.db.rollBack(); throw new Error('Todo conflict'); }
  }

  save(key: string, operation: string, payload: string): void {
    this.db.beginTransaction();
    try {
      const prior = this.find(key, operation);
      if (prior && prior !== payload) throw new Error('Conflict');
      if (!prior) {
        const next = reviseTodos(this.board(key), (JSON.parse(payload) as Batch).items, false);
        this.db.executeSync('INSERT INTO hh_tasks VALUES(?,?,?)', [operation, key, payload]);
        this.putBoard(key, next.board);
      }
      this.db.commit();
    } catch (err) { this.db.rollBack(); throw new Error('Cannot persist tasks'); }
  }

  find(key: string, operation: string): string {
    try {
      const rows = this.db.querySqlSync('SELECT payload FROM hh_tasks WHERE scope=? AND operation=?', [key, operation]);
      try { return rows.goToNextRow() ? rows.getString(0) : ''; } finally { rows.close(); }
    } catch (err) { throw new Error('Cannot read tasks'); }
  }

  plan(key: string, operation: string, value: string = ''): string {
    if (value) this.db.executeSync('INSERT OR IGNORE INTO hh_plans VALUES(?,?,?)', [operation, key, value]);
    const rows = this.db.querySqlSync('SELECT payload FROM hh_plans WHERE scope=? AND operation=?', [key, operation]);
    try { return rows.goToNextRow() ? rows.getString(0) : ''; } finally { rows.close(); }
  }

  remove(key: string): void {
    try {
      this.db.beginTransaction();
      try {
        this.db.executeSync('DELETE FROM hh_children WHERE scope=? OR parent=?', [key, key]);
        for (const table of ['hh_messages', 'hh_index_tail', 'hh_chat_order', 'hh_agents', 'hh_delivery', 'hh_station_requests', 'hh_chat_layout', 'hh_summary_pins', 'hh_contexts', 'hh_outputs', 'hh_schedule', 'hh_branches', 'hh_revisions', 'hh_fix_drafts', 'hh_patch', 'hh_jobs', 'hh_goals', 'hh_evidence', 'hh_receipts', 'hh_sources', 'hh_changes', 'hh_files', 'hh_chats', 'hh_todo_board', 'hh_tasks', 'hh_plans', 'hh_routes', 'harness_events']) {
          this.db.executeSync('DELETE FROM ' + table + ' WHERE scope=?', [key]);
        }
        this.db.commit();
      } catch (error) {
        this.db.rollBack();
        throw new Error('Delete failed');
      }
    } catch (error) { throw new Error('Cannot remove session'); }
  }
}

function reusableInput(input: string): boolean {
  return !!input.trim() && !input.startsWith('【图片】') && !input.startsWith('【会话目标】') &&
    !input.includes('【项目指令 · ') && !input.includes('\n\n【引用资料】') && input !== '/summary' && input.length <= 32000;
}

function line(e: Fact): ChatLine | undefined {
  const id = e.turn + '/' + e.seq;
  if (e.kind === 'history.revised') return { id, kind: 'status', text: '已启用人工修订 #' + e.seq + ' · 基于摘要 #' + e.operation };
  if (e.kind === 'history.restored') return { id, kind: 'status', text: e.text === '0' ?
    '后续请求从原始对话选取历史' : '已恢复摘要 #' + e.text + '，后续对话仍保留' };
  if (e.kind === 'history.summary') return { id, kind: 'status', text: '后续对话将使用此摘要，原始记录仍保留在本机' };
  if (e.kind === 'history.compacted') return { id, kind: 'status', text: '本轮精简或省略 ' + e.text + ' 轮历史，原记录保留在本机' };
  if (e.kind === 'user.accepted') return { id, kind: 'user', text: e.text };
  if (e.kind === 'assistant.completed') return { id, kind: 'answer', text: e.text };
  if (e.kind === 'turn.closed' && e.text !== 'completed') return { id, kind: 'status', text: statusText(e.text) };
  const tool = toolText(e);
  if (tool) return { id, kind: e.text === 'ok' ? 'saved' : 'tool', text: tool };
  return undefined;
}

class BoardStorage implements AgentStorage {
  private db: relationalStore.RdbStore;
  private route: string;
  constructor(db: relationalStore.RdbStore, route: string) { this.db = db; this.route = route; }

  load(key: string): string {
    const rows = this.db.querySqlSync('SELECT body FROM hh_agents WHERE scope=? AND route=?', [key, this.route]);
    try { return rows.goToNextRow() ? rows.getString(0) : ''; } finally { rows.close(); }
  }

  save(key: string, expected: number, value: string): void {
    this.db.beginTransaction();
    try {
      const rows = this.db.querySqlSync('SELECT cast(revision as text) FROM hh_agents WHERE scope=? AND route=?', [key, this.route]);
      try {
        if ((rows.goToNextRow() ? Number(rows.getString(0)) : 0) !== expected) throw new Error('Conflict');
      } finally { rows.close(); }
      this.db.executeSync('INSERT OR REPLACE INTO hh_agents VALUES(?,?,?,?)', [key, this.route, expected + 1, value]);
      this.db.commit();
    } catch (e) { this.db.rollBack(); throw new Error('Stale agent state'); }
  }
}

export interface PcReview {
  preview?: ClickPreview;
  identity?: string;
  id: number;
  step: number;
  title: string;
  details: string;
  button: string;
  progress: string;
  expiresAt: number;
}

interface RecentDesktopTurn {
  value: DesktopTurn;
  at: number;
}

@ObservedV2
export class Workspace {
  @Trace agentState: AgentState | undefined = undefined;
  @Trace agentGroups: string[] = [];
  @Trace agentSkills: string[] = [];
  @Trace agentServices: ServiceInfo[] = [];
  @Trace operatorActions: OperatorAction[] = [];
  @Trace operatorAlias: string = '';
  @Trace operatorResult: string = '';
  private operatorClient?: OperatorClient;
  @Trace agentPages: WebCitation[] = [];
  @Trace agentNotice: string = '';
  @Trace agentBusy: boolean = false;
  @Trace agentAlert: string = '';
  @Trace agentWeb: string = '';
  @Trace agentProfile: string = '';
  private agents?: AgentPlugin;
  private agent?: AgentSession;
  private agentRequest?: RequestSignal;

  private openAgent(id: SessionId): void {
    const plugin = this.agents;
    const db = this.notebook?.db;
    const provider = this.provider;
    if (!plugin || !db || !provider) return;
    const existing = plugin.session(id);
    const notify = (): void => {
      if (this.active && this.agents === plugin && this.chat.session === id.session) this.refreshAgent();
    };
    this.agent = existing ?? new AgentSession(new AgentSpace(id, provider, new BoardStorage(db, this.route), notify),
      () => this.profile?.rows(this.allowed()) ?? [], notify);
    if (!existing) plugin.attach(id, this.agent);
    this.refreshAgent();
  }

  private refreshAgent(): void {
    const session = this.agent;
    const state = session?.space.snapshot();
    this.agentState = state;
    this.agentServices = session?.links.list() ?? [];
    this.agentPages = session?.links.citations() ?? [];
    this.agentWeb = session?.links.source() ?? '';
    const preset = state?.presets[state.selected - 1];
    this.agentProfile = preset ? preset.name + ' · v' + preset.version : '';
    const running = state?.jobs.filter((j: AgentJob) => j.status === 'running').length ?? 0;
    const done = state?.jobs.filter((j: AgentJob) => j.status !== 'running' && !j.notified).length ?? 0;
    this.agentAlert = [running ? running + ' 项运行中' : '', done ? done + ' 项有更新' : ''].filter((s: string) => !!s).join(' · ');
    if (session && !session.space.healthy()) this.agentNotice = '保存失败，请重新进入会话核对状态。';
  }

  private leaveAgent(): void {
    this.closeOperators();
    this.agentRequest?.cancel();
    this.agentRequest = undefined;
    this.agentBusy = false;
    this.agentGroups = [];
    this.agentSkills = [];
    this.agent?.revoke();
    this.agent = undefined;
    this.agentNotice = '';
    this.refreshAgent();
  }

  private agentEdit(edit: (session: AgentSession) => void, write: boolean = true): boolean {
    const agent = this.agent;
    const book = this.notebook;
    if (!agent || !book || !this.ready || !this.active || !this.foreground || this.agentBusy ||
      this.chat.running || this.sharing || this.unresolved || this.remoteReview || this.turnBudget) {
      this.agentNotice = '请先结束当前操作，再调整智能体。';
      return false;
    }
    try {
      if (write && !this.sessions.some((s: SessionSummary) => s.id === this.chat.session)) {
        this.title = '智能体任务';
        book.touch(this.id(), this.owner, this.title);
        this.sessions = book.list(this.owner);
      }
      this.agentNotice = '';
      edit(agent);
      this.refreshAgent();
      return true;
    } catch (e) {
      this.agentNotice = '操作未完成。请检查依赖、负责人、版本、可用任务数与权限。';
      return false;
    }
  }

  agentToggle(group: string, pin: string = ''): boolean {
    if (!this.toolsSupported) { this.agentNotice = '当前模型未开启工具调用。'; return false; }
    return this.agentEdit((s: AgentSession) => {
      const list = pin ? this.agentSkills : this.agentGroups;
      const next = list.includes(group) ? list.filter((v: string) => v !== group) : list.concat([group]);
      if (pin) this.agentSkills = next;
      else this.agentGroups = next;
      s.grant(this.agentGroups, this.agentSkills);
    }, false);
  }

  agentStart(prompt: string, worker: string): boolean {
    return this.agentEdit((s: AgentSession) => { s.space.start(prompt, worker); });
  }

  agentCard(title: string, needs: string[]): boolean {
    return this.agentEdit((s: AgentSession) => { s.space.create(title, needs); });
  }

  agentAction(card: TeamCard, action: string, value: string = ''): boolean {
    return this.agentEdit((s: AgentSession) => {
      if (action === 'run') s.space.start('', card.owner, card.id, card.revision);
      else s.space.change(card.id, card.revision, action, action === 'claim' ? value : card.owner, value);
    });
  }

  agentJob(id: string, stop: boolean): boolean {
    return this.agentEdit((s: AgentSession) => {
      if (stop) s.space.cancel(id);
      else s.space.acknowledge([id]);
    });
  }

  agentSave(input: string, base: number): boolean {
    return this.agentEdit((s: AgentSession) => { s.space.savePreset(input, base); });
  }

  agentSelect(index: number): boolean {
    return this.agentEdit((s: AgentSession) => {
      s.space.select(index);
      this.revokeReads();
      this.selected = '';
      this.agentGroups = [];
      this.agentSkills = [];
      s.revoke();
    });
  }

  agentTarget(ticket: Ticket): string {
    if (ticket.tool !== 'connector_call') return ticket.target;
    try {
      return this.agent?.target(ticket.tool, ticket.input) === ticket.target ? ticket.target : '';
    } catch (e) { return ''; }
  }

  async agentLink(alias: string, endpoint: McpEndpoint, transport?: RemoteTransport): Promise<void> {
    const s = this.agent;
    if (!s || !this.agentEdit(() => {}, false)) return;
    const signal = new RequestSignal();
    this.agentRequest = signal;
    this.agentBusy = true;
    try {
      await s.links.connect(alias, endpoint, signal, transport);
      if (this.agent === s && !signal.isCancelled() && endpoint.url === 'https://learn.microsoft.com/api/mcp' &&
        endpoint.modelTools?.some((spec) => spec.name === 'microsoft_docs_fetch') &&
        endpoint.modelTools?.some((spec) => spec.name === 'microsoft_docs_search')) s.links.setWeb(new LearnWeb(s.links, alias));
    } catch (e) {
      if (this.agent === s && !signal.isCancelled()) this.agentNotice = '连接失败，请检查网络、服务和工具契约。';
    } finally {
      if (this.agentRequest === signal) { this.agentBusy = false; this.agentRequest = undefined; this.refreshAgent(); }
    }
  }

  closeOperators(): void {
    if (!this.operatorAlias) return;
    if (this.agentRequest) {
      this.agentRequest.cancel();
      this.agent?.links.disconnect(this.operatorAlias);
      this.agentRequest = undefined;
      this.agentBusy = false;
      this.agentNotice = '请求已停止。请核对工作站状态，确认后再重新连接。';
      this.refreshAgent();
    }
    this.operatorAlias = '';
    this.operatorClient = undefined;
    this.operatorActions = [];
    this.operatorResult = '';
  }

  async openOperators(service: ServiceInfo): Promise<void> {
    const session = this.agent;
    if (!session || !this.agentEdit(() => {}, false)) return;
    const client = new OperatorClient(session.links, service);
    const signal = new RequestSignal();
    this.operatorAlias = service.alias;
    this.operatorClient = client;
    this.operatorActions = [];
    this.operatorResult = '';
    this.agentRequest = signal;
    this.agentBusy = true;
    try {
      const rows = await client.list(signal);
      if (client === this.operatorClient && !signal.isCancelled()) this.operatorActions = rows;
    } catch (e) {
      if (client === this.operatorClient) {
        this.closeOperators();
        if (this.agent === session && this.foreground) this.agentNotice = '无法读取操作目录，请检查连接和资源登记。';
      }
    } finally {
      if (this.agentRequest === signal) { this.agentBusy = false; this.agentRequest = undefined; this.refreshAgent(); }
    }
  }

  operatorPreview(row: OperatorAction, value: string): string {
    this.operatorResult = '';
    this.agentNotice = '';
    try {
      const request = this.operatorClient?.preview(row, value);
      if (request) return request.url + '\n' + request.tool + '\n' + request.input;
    } catch (e) {}
    this.agentNotice = '请检查输入长度和服务连接。';
    return '';
  }

  async runOperator(row: OperatorAction, value: string, review: string): Promise<void> {
    const session = this.agent;
    const client = this.operatorClient;
    if (!session || !client || !review || !this.agentEdit(() => {}, false)) return;
    const signal = new RequestSignal();
    this.agentRequest = signal;
    this.agentBusy = true;
    this.operatorResult = '';
    try {
      const result = await client.run(row, value, async (request: Outbound): Promise<boolean> => {
        return this.foreground && client === this.operatorClient && request.url + '\n' + request.tool + '\n' + request.input === review;
      }, signal);
      if (client === this.operatorClient && !signal.isCancelled()) this.operatorResult = result || '已完成，无文本输出。';
    } catch (e) {
      if (client === this.operatorClient) {
        this.closeOperators();
        if (session === this.agent && this.foreground) this.agentNotice = '结果未确认。请先核对工作站状态，再决定是否重新连接。';
      }
    } finally {
      if (this.agentRequest === signal) { this.agentBusy = false; this.agentRequest = undefined; this.refreshAgent(); }
    }
  }

  agentDisconnect(alias: string): void {
    if (this.operatorAlias === alias) this.closeOperators();
    this.agentRequest?.cancel();
    this.agent?.links.disconnect(alias);
    this.refreshAgent();
  }

  async agentBrowse(query: string, ref: string = ''): Promise<string> {
    const session = this.agent;
    if (!session || !this.agentEdit(() => {}, false)) return '';
    this.agentBusy = true;
    const signal = new RequestSignal();
    this.agentRequest = signal;
    try {
      if (ref) return await session.links.read(ref, signal);
      const hits = await session.links.search(query, signal);
      if (!hits.length) this.agentNotice = '未找到可引用的结果。';
    } catch (e) {
      if (!signal.isCancelled()) this.agentNotice = '检索失败，请核对来源或重新连接。';
    } finally {
      if (this.agentRequest === signal) { this.agentBusy = false; this.agentRequest = undefined; this.refreshAgent(); }
    }
    return '';
  }

  @Trace todos: TodoBoard = { version: 0, items: [] };
  @Trace todoNotice: string = '';

  private displayTodos(value: TodoBoard): void {
    this.todos = value;
    this.chat.tasks = value.items.map((item: ProgressItem) => item.title);
  }

  reloadTodos(): void {
    if (!this.notebook || !this.active) return;
    this.displayTodos(this.notebook.board(sessionKey(this.id())));
  }

  private commitTodos(session: string, base: TodoBoard, next: TodoBoard): boolean {
    if (!this.active || !this.foreground || !this.ready || !this.notebook || this.chat.running ||
      this.unresolved || session !== this.chat.session || base !== this.todos) return false;
    try {
      this.notebook.editBoard(sessionKey(this.id()), base, next);
      this.displayTodos(next);
      this.todoNotice = '';
      return true;
    } catch (err) {
      this.todoNotice = '未写入。请重新核对最新清单与草稿的差异。';
      this.reloadTodos();
      return false;
    }
  }

  toggleTodo(session: string, item: ProgressItem): boolean {
    if (!this.todos.items.includes(item)) return false;
    return this.commitTodos(session, this.todos, progressItem(this.todos, item.id, !item.done));
  }

  previewTodos(text: string): TodoChange {
    if (text.length > 32000) throw new Error('Too long');
    const lines = text.split(/\r?\n/).filter((s: string) => !!s.trim());
    if (lines.length > 250) throw new Error('Too many items');
    return reviseTodos(this.todos, lines, true);
  }

  replaceTodos(session: string, version: number, text: string, preview: TodoChange): boolean {
    const next = this.previewTodos(text);
    if (version !== this.todos.version || JSON.stringify(preview) !== JSON.stringify(next)) {
      this.todoNotice = '清单已变化，请再次预览。';
      return false;
    }
    return this.commitTodos(session, this.todos, next.board);
  }

  @Trace queue: ScheduledTask[] = [];
  @Trace queueNotice: string = '';
  private schedule?: ScheduleStore;
  private runningTask: string = '';
  private scheduleSignal?: RequestSignal;
  private refreshAfter: number = 0;
  private foregroundSince: number = Date.now();
  cancelReminder: (id: number) => void = () => {};

  refreshQueue(): void {
    this.queue = this.schedule?.list() ?? [];
    this.refreshAfter = Date.now() + 15000;
  }

  enqueue(seconds: number, prompt: string = '', approvedRoute: string = '', repeat: boolean = false): ScheduledTask {
    const store = this.schedule;
    const book = this.notebook;
    if (!store || !book || !this.active || !this.foreground || !this.ready || this.chat.running ||
      !Number.isInteger(seconds) || seconds < 5 || seconds > 86400 || prompt.length > 2000 ||
      (prompt && (!prompt.trim() || !this.route || !this.destination || this.route !== approvedRoute))) throw new Error('Invalid schedule');
    const id = this.id();
    if (!this.sessions.some((s: SessionSummary) => s.id === id.session)) {
      book.touch(id, this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    const task = store.add(sessionKey(id), this.title, prompt ? this.route : '', prompt ? this.chat.model : '本机检查',
      prompt.trim(), Date.now() + seconds * 1000, repeat ? seconds * 1000 : 0);
    this.refreshQueue();
    return task;
  }

  get scheduleRoute(): string { return this.route; }

  bindReminder(task: ScheduledTask, reminder: number): boolean {
    if (!this.active || !this.schedule || task.status !== 'queued' || task.due <= Date.now()) return false;
    const updated = this.schedule.change(task, (next: ScheduledTask) => { next.reminder = reminder; });
    this.refreshQueue();
    return !!updated;
  }

  updateTask(task: ScheduledTask, action: string): void {
    const store = this.schedule;
    if (!this.active || !this.foreground || !store || !this.queue.some((item: ScheduledTask) => item.revision === task.revision)) return;
    if (action === 'skip' && task.interval && task.status === 'missed') {
      store.change(task, (next: ScheduledTask) => {
        const elapsed = Math.max(task.missed ?? 1, missedTriggers(task.due, task.interval ?? 0, Date.now()));
        next.due += elapsed * (task.interval ?? 0);
        next.lastDecision = '已跳过 ' + elapsed + ' 次';
        next.missed = 0;
        next.status = 'queued';
      });
    }
    if (action === 'delete' && !['running','queued','missed'].includes(task.status)) store.remove(task);
    if (action === 'cancel' && ['queued','running','missed'].includes(task.status)) {
      const stopped = store.change(task, (next: ScheduledTask) => { next.status = 'cancelled'; next.reminder = -1; });
      if (stopped && task.reminder >= 0) this.cancelReminder(task.reminder);
      if (stopped && this.runningTask === task.id) this.scheduleSignal?.cancel();
    }
    if (action === 'retry' && ['interrupted','failed','expired'].includes(task.status) && (!task.route || task.route === this.route)) {
      store.change(task, (next: ScheduledTask) => {
        next.status = 'queued';
        next.due = Date.now();
        next.result = '';
      });
    }
    this.refreshQueue();
  }

  async runDue(now: number = Date.now(), approval?: ScheduledTask): Promise<void> {
    const store = this.schedule;
    const docs = this.documents;
    if (!this.active || !this.foreground || !this.ready || !store || !docs || this.runningTask) return;
    try {
      if (now >= this.refreshAfter) this.refreshQueue();
      const stale = this.queue.find((item: ScheduledTask) => item.status === 'running' && now - item.started > 120000);
      if (stale) {
        store.change(stale, (item: ScheduledTask) => { item.status = 'interrupted'; });
        this.refreshQueue();
      }
      const missed = this.queue.find((item: ScheduledTask) => item.status === 'missed' && !!item.interval &&
        missedTriggers(item.due, item.interval, now) > (item.missed ?? 0));
      if (missed && !approval) {
        store.change(missed, (next: ScheduledTask) => { next.missed = missedTriggers(missed.due, missed.interval ?? 0, now); });
        this.refreshQueue();
      }
      const task = approval ?? this.queue.find((item: ScheduledTask) => item.status === 'queued' && item.due <= now &&
        (item.interval || !item.route || now - item.due > 600000 || (this.route === item.route && !this.chat.running && !this.unresolved)));
      if (!task) return;
      const interval = task.interval ?? 0;
      const count = interval ? missedTriggers(task.due, interval, now) : 1;
      if (approval) {
        if (!interval || task.status !== 'missed' || !count || count !== task.missed ||
          (task.route && (task.route !== this.route || !this.destination || this.chat.running || this.unresolved))) {
          this.queueNotice = '触发次数或模型状态已变化，请重新核对。';
          this.refreshQueue();
          return;
        }
      } else if (interval && (task.route || count > 1 || task.due < this.foregroundSince || now - task.due > 5000)) {
        store.change(task, (next: ScheduledTask) => {
          next.status = 'missed';
          next.missed = count;
          next.reminder = -1;
        });
        this.refreshQueue();
        return;
      }
      const model = this.provider;
      const expired = !interval && !!task.route && now - task.due > 600000;
      const claimed = store.change(task, (next: ScheduledTask) => {
        next.status = expired ? 'expired' : 'running';
        next.started = now;
        if (!expired) next.attempts++;
        next.reminder = -1;
      });
      this.refreshQueue();
      if (!claimed || expired) return;
      this.runningTask = task.id;
      const signal = new RequestSignal();
      this.scheduleSignal = signal;
      let status = 'completed';
      let result = '';
      let usage = 0;
      const timer = setTimeout(() => signal.cancel(), 90000);
      try {
        if (task.route) {
          if (!model || !this.destination || this.route !== task.route) throw new Error('Model changed');
          const stopped = new Promise<never>((resolve, reject) => {
            signal.onCancel(() => reject(new Error('Cancelled')));
          });
          const request = (model.forTurn?.() ?? model).stream({
            tools: [], messages: [{ role: 'user', content: task.prompt }]
          }, () => {}, signal);
          const reply = await Promise.race([request, stopped]);
          if (!reply || reply.calls.length || !reply.text.trim()) throw new Error('Invalid reply');
          result = reply.text.slice(0, 4000).replace(/[\uD800-\uDBFF]$/, '') + (reply.text.length > 4000 ? '…' : '');
          usage = reply.totalTokens ?? 0;
        } else result = inspectCopies(docs, task.scope);
      } catch (err) { status = 'failed'; }
      finally { clearTimeout(timer); }
      if (signal.isCancelled()) status = 'interrupted';
      store.change(claimed, (item: ScheduledTask) => {
        item.status = status;
        if (interval && status === 'completed') {
          item.due = task.due + count * interval;
          item.status = 'queued';
          item.lastDecision = approval ? '已执行一次，合并 ' + count + ' 个触发点' : '已按时执行';
          item.missed = 0;
        }
        item.result = status === 'completed' ? result : '';
        item.tokens += usage;
      });
      this.refreshQueue();
    } catch (err) { this.queueNotice = '任务状态未能更新，请重新打开队列核对。'; }
    finally {
      this.runningTask = '';
      this.scheduleSignal = undefined;
    }
  }

  @Trace groups: JobGroup[] = [];
  @Trace jobNotice: string = '';
  @Trace resuming: boolean = false;
  private jobStore?: JobStore;
  private recovery?: RequestSignal;

  private saveEvidence(group: JobGroup, evidence: Evidence): void {
    if (!this.ready || !this.active || !this.foreground || this.chat.running || !this.jobStore ||
      group.scope !== sessionKey(this.id()) || !this.groups.includes(group)) throw new Error('Unavailable');
    const updated = this.jobStore.attach(group, evidence);
    this.groups = this.groups.map((item: JobGroup) => item.operation === updated.operation ? updated : item);
  }

  captureFiles(group: JobGroup): void {
    const docs = this.documents;
    if (!docs || !this.names.length) throw new Error('Missing files');
    const key = sessionKey(this.id());
    const files = docs.names(key).map((name: string): FileVersion => ({ name, digest: textDigest(docs.read(key, name)) }));
    if (!files.length) throw new Error('Missing files');
    this.saveEvidence(group, { source: '会话副本', captured: Date.now(), files, detail: inspectCopies(docs, key) });
  }

  @Trace autoRepairId: string = '';
  @Trace autoRepairNotice: string = '';
  private armed?: RepairPermit;
  private autoTimer: number = -1;

  reviewOpinion(source: RepairSource): string {
    const group = this.groups.find((g: JobGroup) => g.operation === source.group && g.route === source.route);
    if (!group?.roundtable || !group.steps.every((step: JobStep) => step.status === 'completed')) return '';
    return delivery(group);
  }

  nextFragments(revision: RevisionInfo): ChangeEntry[] {
    const patch = this.lastPatch();
    if (!patch || !this.filesEnabled || !this.destination || !revision.group || revision.history.length >= 4 ||
      JSON.stringify(this.currentRevision()) !== JSON.stringify(revision)) throw new Error('Unavailable');
    return this.exportPatch(patch.operation).files.filter((item: ChangeEntry) =>
      revision.delta.some((delta: ProjectEdit) => delta.name === item.name));
  }

  revokeNext(): void {
    if (this.autoTimer >= 0) clearTimeout(this.autoTimer);
    this.autoTimer = -1;
    this.armed = undefined;
    this.autoRepairId = '';
    this.autoRepairNotice = '';
  }

  armNext(revision: RevisionInfo, files: ChangeEntry[], instruction: string): void {
    const patch = this.lastPatch();
    if (!patch || this.armed || !this.planAvailable(this.chat.session, this.route) || !instruction.trim() ||
      instruction.length > 600 || !files.length || JSON.stringify(files) !== JSON.stringify(this.nextFragments(revision)) ||
      !this.groups.some((g: JobGroup) => g.operation === revision.group && g.route === this.route) ||
      this.documents?.fixDraft(sessionKey(this.id()))) throw new Error('Invalid permit');
    const id = this.currentChangeId();
    const task = this.groups.find((g: JobGroup) => g.operation === revision.group);
    if (task?.evidence?.some((item: Evidence) => item.changeId === id)) throw new Error('Receipt already attached');
    if (id !== revision.history[revision.history.length - 1]) throw new Error('Stale revision');
    this.armed = { id, session: this.chat.session, route: this.route, operation: patch.operation,
      group: revision.group, head: revision.head, station: revision.station, expires: Date.now() + 600000,
      files: files.map((item: ChangeEntry) => item.name), instruction };
    this.autoRepairId = id;
    this.autoTimer = setTimeout(() => this.revokeNext(), 600000);
  }

  private async proposeNext(permit: RepairPermit, receipt: Evidence): Promise<void> {
    if (receipt.failure !== 'test' && receipt.failure !== 'build') return;
    const patch = this.lastPatch();
    if (Date.now() >= permit.expires || !patch || patch.operation !== permit.operation ||
      !this.planAvailable(permit.session, permit.route) || !this.filesEnabled || receipt.source !== permit.station ||
      receipt.head !== permit.head || this.documents?.fixDraft(sessionKey(this.id()))) return;
    const session = this.chat.session;
    this.autoRepairNotice = '正在按一次性授权生成建议…';
    try {
      const source = this.repairSource(permit.group, permit.id);
      await this.suggestRepair(source, permit.files, permit.instruction);
      this.autoRepairNotice = '修订建议已保存。请到原任务的执行记录中审阅，尚未应用。';
    } catch (err) {
      this.autoRepairNotice = '未生成有效建议。授权已结束，请在原任务中手动审阅。';
    } finally {
      if (!this.active || !this.foreground || this.chat.session !== session) this.autoRepairNotice = '';
    }
  }

  private repairSignal?: RequestSignal;

  cancelRepair(): void { this.repairSignal?.cancel(); }

  currentRevision(): RevisionInfo | undefined {
    const patch = this.lastPatch();
    return patch ? this.documents?.revision(sessionKey(this.id()), patch.operation) : undefined;
  }

  prepareRepairDemo(): void {
    if (!(this.provider instanceof LocalDemo) || !this.filesEnabled || this.names.length || this.selected ||
      this.chat.running || this.unresolved || !this.active || !this.foreground || !this.ready) throw new Error('Busy');
    const preamble = (name: string): string => name === 'src/Release.ets' ? "// 渠道配置\nconst channel = 'internal';\n" : '';
    const docs = demoPatch.edits.map((item: ProjectEdit): DocumentText =>
      ({ name: item.name, text: preamble(item.name) + item.oldText + '\n' }));
    const files = demoPatch.edits.map((item: ProjectEdit): ChangeEntry => ({
      name: item.name, oldText: item.oldText, newText: item.newText,
      baseSha256: textDigest(preamble(item.name) + item.oldText + '\n'), resultSha256: textDigest(preamble(item.name) + item.newText + '\n')
    }));
    const set: ChangeSet = { format: 'hcompass.changes.v1', files };
    this.importProject(this.chat.session, docs);
    this.applyChanges(this.chat.session, JSON.stringify(set));
  }

  repairSource(group: string, id: string): RepairSource {
    const patch = this.lastPatch();
    if (!patch || !this.filesEnabled || this.selected || this.unresolved || this.chat.running ||
      !this.provider || !this.documents || !this.active || !this.foreground || !this.ready) throw new Error('Unavailable');
    const key = sessionKey(this.id());
    const change = this.exportPatch(patch.operation);
    const changeId = changeIdOf(change);
    const rev = this.currentRevision();
    const round = rev?.history.length ?? 1;
    if (round > 3 || changeId !== id) throw new Error('Stale repair');
    if (!group && this.provider instanceof LocalDemo) {
      if (rev || !change.files.every((item: ChangeEntry, i: number) => item.name === demoPatch.edits[i]?.name &&
        item.newText === demoPatch.edits[i]?.newText)) throw new Error('Not the sample');
      return { session: this.chat.session, route: this.route, batch: patch.operation, changeId,
        group, station: '', head: '', ended: '', phase: 'demo', issues: ['变更文件 #1 · 第 2 行，第 7 列 · 类型不匹配', '离线示例 · 发布渠道应为 beta'],
        files: change.files, round };
    }
    const task = this.jobStore?.list(key, false).find((g: JobGroup) => g.operation === group && g.route === this.route);
    const issue = task?.evidence?.filter((e: Evidence) => e.changeId === id).slice(-1)[0];
    if (!this.destination || !task || !issue || !issue.head || (issue.failure !== 'test' && issue.failure !== 'build') ||
      (rev && (issue.head !== rev.head || issue.source !== rev.station || rev.group !== group))) {
      throw new Error('Stale failure');
    }
    return { session: this.chat.session, route: this.route, batch: patch.operation, changeId, group,
      station: issue.source, head: issue.head, ended: issue.detail, phase: issue.failure,
      issues: issue.issues ?? [], files: change.files, round };
  }

  restoreRepair(source: RepairSource): RepairPreview | undefined {
    const raw = this.documents?.fixDraft(sessionKey(this.id()));
    if (!raw) return undefined;
    const cached = JSON.parse(raw) as RepairPreview;
    return JSON.stringify(cached.source) === JSON.stringify(source) ? cached : undefined;
  }

  private checkRepair(source: RepairSource): void {
    if (JSON.stringify(source) !== JSON.stringify(this.repairSource(source.group, source.changeId))) {
      throw new Error('Stale source');
    }
  }

  windowFor(name: string, line: number, editable: boolean): SourceWindow {
    if (!this.ready || !this.filesEnabled || !this.foreground || !this.active || this.chat.running ||
      !this.documents || !this.names.includes(name)) throw new Error('Unavailable');
    const text = this.readDocument(name);
    return sourceWindow(name, text, textDigest(text), line, editable);
  }

  private validateWindows(windows: SourceWindow[]): void {
    for (const w of windows) {
      if (JSON.stringify(w) !== JSON.stringify(this.windowFor(w.name, w.line, w.editable))) {
        throw new Error('Stale context');
      }
    }
  }

  mergeBase(operation: string, name: string): string {
    const store = this.documents;
    if (!this.filesEnabled || !store || this.selected || this.unresolved) throw new Error('Unavailable');
    const file = this.exportPatch(operation).files.find((item: ChangeEntry) => item.name === name);
    if (!file) throw new Error('Invalid merge');
    const base = store.baseline(sessionKey(this.id()), this.currentRevision()?.root ?? operation, name);
    if (textDigest(base) !== file.baseSha256) throw new Error('Invalid base');
    return base;
  }

  mergeDrafts(operation: string, drafts: MergeDraft[]): ChangeSet {
    const change = this.exportPatch(operation);
    const seen = new Set<string>();
    let changed = false;
    for (const draft of drafts) {
      const name = draft.name;
      if (seen.has(name) || this.mergeBase(operation, name) !== draft.base || this.readDocument(name) !== draft.local) {
        throw new Error('Stale merge');
      }
      seen.add(name);
      if (draft.base === draft.incoming) {
        if (draft.result !== draft.local) throw new Error('Unexpected edit');
        continue;
      }
      const index = change.files.findIndex((file: ChangeEntry) => file.name === name);
      const item = this.mergedPatch(operation, name, draft.incoming, draft.result);
      change.files[index] = item.files[index];
      changed = true;
    }
    if (!changed) throw new Error('No changed base');
    return parseChangeSet(JSON.stringify(change));
  }

  mergedPatch(operation: string, name: string, incoming: string, result: string): ChangeSet {
    const base = this.mergeBase(operation, name);
    if (incoming === base || !incoming.trim() || !result.trim() || new util.TextEncoder().encodeInto(incoming).length > 65536 ||
      new util.TextEncoder().encodeInto(result).length > 65536 ||
      /[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(incoming + result) ||
      /^(<<<<<<<|=======|>>>>>>>)/m.test(result)) throw new Error('Invalid merge');
    const change = this.exportPatch(operation);
    const edit = compactEdit(name, incoming, result);
    const index = change.files.findIndex((file: ChangeEntry) => file.name === name);
    change.files[index] = { name, oldText: edit.oldText, newText: edit.newText,
      baseSha256: textDigest(incoming), resultSha256: textDigest(result) };
    return parseChangeSet(JSON.stringify(change));
  }

  branchHistory(): BranchRun[] {
    if (!this.documents || !this.ready || !this.active || !this.filesEnabled) return [];
    return this.documents.branchHistory(sessionKey(this.id())).map((value: string): BranchRun => JSON.parse(value) as BranchRun);
  }

  private branchStore(source: RepairSource): DocumentStore {
    this.checkRepair(source);
    const store = this.documents;
    if (!store || this.armed || store.fixDraft(sessionKey(this.id()))) throw new Error('Resolve pending repair');
    return store;
  }

  async compareRepairs(source: RepairSource, files: string[], strategies: string[], reviewer?: RoleBinding): Promise<BranchRun> {
    const provider = this.provider;
    const store = this.branchStore(source);
    if (!provider || (!this.destination && !(provider instanceof LocalDemo))) throw new Error('Unavailable');
    const checkpoint = JSON.parse(JSON.stringify(source)) as RepairSource;
    const selected = files.slice();
    const main = this.chat.model + (this.destination ? ' · ' + this.destination : '');
    if (reviewer && (reviewer.index !== 1 || !this.destination)) throw new Error('Invalid reviewer');
    const second = reviewer ? this.boundProvider(reviewer) : provider;
    const labels = [main, reviewer ? reviewer.label + ' · ' + reviewer.endpoint : main];
    const signal = new RequestSignal();
    this.repairSignal = signal;
    this.chat.running = true;
    const timer = setTimeout(() => signal.cancel(), 90000);
    let options: BranchCandidate[];
    try {
      const stop = new Promise<never>((resolve, reject) => {
        signal.onCancel(() => reject(new Error('Cancelled')));
      });
      options = await Promise.race([forkRepairs(checkpoint, selected, strategies.slice(),
        [provider, second], labels, signal), stop]);
    } finally {
      clearTimeout(timer);
      this.chat.running = false;
      this.repairSignal = undefined;
    }
    if (signal.isCancelled() || provider !== this.provider || store !== this.branchStore(checkpoint)) {
      throw new Error('Stale checkpoint');
    }
    const key = sessionKey(this.id());
    for (const option of options) {
      if (option.problem) continue;
      try {
        option.changeId = store.previewRepair(key, checkpoint.batch, checkpoint.changeId, candidateEdits(checkpoint, option)).id;
      } catch (err) { option.problem = '本地预检失败，可能存在重复修订、片段冲突或超限'; }
    }
    // 同一检查点再次生成相同变更时，保留已经核对的验证结论。
    for (const earlier of this.branchHistory()) {
      if (JSON.stringify(earlier.source) !== JSON.stringify(checkpoint)) continue;
      for (const option of options) {
        const match = earlier.options.find((candidate: BranchCandidate) =>
          !!candidate.receipt && candidate.changeId === option.changeId);
        if (match?.receipt) option.receipt = match.receipt;
      }
    }
    const run: BranchRun = { id: util.generateRandomUUID(), created: Date.now(), source: checkpoint, selected, options, winner: -1 };
    store.saveBranches(key, run.id, JSON.stringify(run));
    return run;
  }

  canChoose(run: BranchRun): boolean {
    try {
      this.branchStore(run.source);
      return run.winner === -1 && this.branchHistory().some((item: BranchRun) => JSON.stringify(item) === JSON.stringify(run));
    } catch (err) { return false; }
  }

  candidateSet(run: BranchRun, index: number, station: string): ChangeSet {
    const item = run.options[index];
    if (!this.canChoose(run) || !item?.changeId || item.problem || station !== run.source.station) {
      throw new Error('Invalid candidate');
    }
    const source = run.source;
    const plan = this.branchStore(source).previewRepair(sessionKey(this.id()), source.batch, source.changeId,
      candidateEdits(source, item));
    if (plan.id !== item.changeId) throw new Error('Changed candidate');
    return plan.next;
  }

  bindCandidate(run: BranchRun, index: number, url: string, result: string): BranchRun {
    const set = this.candidateSet(run, index, url);
    const proof = workstationRecord(url, result);
    if (!url || !proof || proof.head !== run.source.head || proof.changeId !== changeIdOf(set) ||
      (!proof.failure && (proof.files.length !== set.files.length || proof.files.some((file: FileVersion, i: number) =>
        file.name !== set.files[i].name || file.digest !== set.files[i].resultSha256)))) throw new Error('Unrelated review');
    const updates: BranchUpdate[] = [];
    let updated: BranchRun | undefined;
    for (const entry of this.branchHistory()) {
      if (entry.winner !== -1 || JSON.stringify(entry.source) !== JSON.stringify(run.source)) continue;
      const before = JSON.stringify(entry);
      for (const item of entry.options) {
        if (item.changeId !== proof.changeId) continue;
        if (item.receipt && reviewFinished(item.receipt) >= reviewFinished(proof)) throw new Error('Older review');
        item.receipt = proof;
      }
      const after = JSON.stringify(entry);
      if (after !== before) updates.push({ id: entry.id, before, after });
      if (entry.id === run.id) updated = entry;
    }
    if (!updated) throw new Error('Expired branch');
    this.branchStore(run.source).saveCandidateReviews(sessionKey(this.id()), updates);
    return updated;
  }

  chooseRepair(run: BranchRun, index: number): RevisionInfo {
    const source = run.source;
    this.candidateSet(run, index, source.station);
    const item = run.options[index];
    if (item.receipt?.failure) throw new Error('Failed verification');
    const before = JSON.stringify(run);
    const saved = JSON.parse(before) as BranchRun;
    saved.winner = index;
    const revision = this.branchStore(source).repair(sessionKey(this.id()), 'repair-' + util.generateRandomUUID(),
      source.batch, source.changeId, '', candidateEdits(source, item), source.station, source.head, source.group,
      item.tokens, [], { id: run.id, before, after: JSON.stringify(saved), expected: item.changeId });
    this.reloadNames();
    return revision;
  }

  async suggestRepair(source: RepairSource, selected: string[], instruction: string,
    windows: SourceWindow[] = [], parent?: RepairPreview, opinion: string = ''): Promise<RepairPreview> {
    const provider = this.provider;
    const store = this.documents;
    if (!provider || !store || (!this.destination && !(provider instanceof LocalDemo))) throw new Error('Unavailable');
    this.checkRepair(source);
    const key = sessionKey(this.id());
    if (opinion && this.reviewOpinion(source) !== opinion) throw new Error('Changed review');
    const previous = store.fixDraft(key);
    if (parent && JSON.stringify(parent) !== previous) throw new Error('Stale draft');
    const views = JSON.parse(JSON.stringify(windows)) as SourceWindow[];
    this.validateWindows(views);
    const signal = new RequestSignal();
    this.repairSignal = signal;
    this.chat.running = true;
    const timer = setTimeout(() => signal.cancel(), 90000);
    let result: RepairPreview;
    try {
      const stop = new Promise<never>((resolve, reject) => {
        signal.onCancel(() => reject(new Error('Cancelled')));
      });
      result = await Promise.race([proposeRepair(source, selected.slice(), instruction, provider, signal, views, parent, opinion), stop]);
    } finally {
      clearTimeout(timer);
      this.chat.running = false;
      this.repairSignal = undefined;
    }
    if (signal.isCancelled() || provider !== this.provider || store.fixDraft(key) !== previous) throw new Error('Expired');
    this.checkRepair(source);
    this.validateWindows(views);
    store.saveFixDraft(key, JSON.stringify(result));
    return result;
  }

  discardRepair(preview: RepairPreview): void {
    const key = sessionKey(this.id());
    if (this.documents?.fixDraft(key) === JSON.stringify(preview)) this.documents.saveFixDraft(key, '');
  }

  approveRepair(preview: RepairPreview, names: string[]): RevisionInfo {
    const store = this.documents;
    const source = preview.source;
    this.checkRepair(source);
    if (!store) throw new Error('Unavailable');
    this.validateWindows(preview.windows ?? []);
    const ranges = (preview.scoped ?? []).filter((entry: ScopedEdit) => names.includes(entry.edit.name));
    const edits = reviewedEdits(preview, names);
    const result = store.repair(sessionKey(this.id()), 'repair-' + util.generateRandomUUID(), source.batch,
      source.changeId, JSON.stringify(preview), edits, source.station, source.head, source.group, preview.tokens, ranges);
    this.reloadNames();
    return result;
  }

  currentChangeId(): string {
    const patch = this.lastPatch();
    if (!patch) throw new Error('Missing patch');
    return changeIdOf(this.exportPatch(patch.operation));
  }

  linkReceipt(group: JobGroup, url: string, result: string): void {
    const receipt = workstationRecord(url, result);
    if (!receipt || (receipt.changeId && receipt.changeId !== this.currentChangeId())) throw new Error('Invalid receipt');
    const lineage = receipt.changeId ? this.currentRevision() : undefined;
    const bound = group.roundtable?.changeId;
    if (bound && receipt.changeId && (lineage?.history[0] ?? receipt.changeId) !== bound &&
      receipt.changeId !== bound) throw new Error('Unrelated review');
    if (lineage && lineage.group && (lineage.group !== group.operation || lineage.station !== url ||
      lineage.head !== receipt.head)) throw new Error('Verification source changed');
    if (receipt.changeId && receipt.files.length) {
      const patch = this.lastPatch();
      if (!patch) throw new Error('Missing patch');
      const changes = this.exportPatch(patch.operation).files;
      if (changes.length !== receipt.files.length || changes.some((file: ChangeEntry, i: number) =>
        receipt.files[i].name !== file.name || receipt.files[i].digest !== file.resultSha256)) {
        throw new Error('Changed result');
      }
    }
    this.saveEvidence(group, receipt);
    const permit = this.armed;
    if (permit && permit.group === group.operation && permit.id === receipt.changeId) {
      this.revokeNext();
      this.proposeNext(permit, receipt).catch(() => { this.autoRepairNotice = '本次授权已结束。'; });
    }
  }

  draftDiagnosis(group: JobGroup, receipt: Evidence): boolean {
    if (!this.groups.includes(group) || group.scope !== sessionKey(this.id()) || this.selected || this.unresolved ||
      this.chat.draft.trim() || this.references.length || this.activeRules.length || this.imageData || !receipt.changeId ||
      !receipt.failure || !receipt.feedback || !group.evidence?.includes(receipt)) return false;
    try {
      if (this.currentChangeId() !== receipt.changeId) return false;
      const latest = group.evidence.filter((e: Evidence) => e.changeId === receipt.changeId).slice(-1)[0];
      if (latest !== receipt) return false;
      const hint = receipt.failure === 'test' || receipt.failure === 'build' ?
        '请先列出定位问题所需的最少信息。经我确认后再核对会话副本并提出最小修订方案。' :
        '请优先检查工作站环境、基线与执行阶段，不要直接修改源码。';
      this.chat.draft = receipt.feedback + '。' + hint + '目前没有详细日志，请勿推测具体原因或宣称验证通过。';
      return true;
    } catch (err) { return false; }
  }

  compareFiles(group: JobGroup, item: Evidence): string {
    const docs = this.documents;
    if (!docs || !item.files.length || group.scope !== sessionKey(this.id())) return '';
    const names = docs.names(group.scope);
    const changed = item.files.filter((file: FileVersion) => !names.includes(file.name) ||
      textDigest(docs.read(group.scope, file.name)) !== file.digest).map((file: FileVersion) => file.name);
    if (item.source !== '会话副本') {
      return changed.length ? '所列文件缺失或不同 · ' + changed.join('、') : '所列文件与当前副本一致，仅核对所列文件';
    }
    const added = names.filter((name: string) => !item.files.some((file: FileVersion) => file.name === name));
    return changed.length || added.length ? '版本已变化 · ' + changed.concat(added).join('、') : '与当前副本一致';
  }

  activity(): string[] {
    if (!this.runtime || !this.ready || !this.active || !this.foreground) return [];
    const rows = this.runtime.readAfter(this.id());
    const entries: string[] = [];
    for (let i = rows.length - 1; i >= 0 && entries.length < 40; i--) {
      const e = rows[i];
      let text = '';
      if (e.kind === 'tool.requested') text = '请求工具 · ' + e.text;
      if (e.kind === 'approval.resolved') text = '审批 · ' + e.text;
      if (e.kind === 'tool.started') text = '执行工具 · ' + e.text;
      if (e.kind === 'tool.finished') text = '工具结束 · ' + e.text;
      if (e.kind === 'tool.reconciled') text = '工具核对 · ' + e.text;
      if (e.kind === 'model.usage') text = '上报 ' + e.text + ' Token';
      if (e.kind === 'turn.closed') text = '本轮结束 · ' + e.text;
      if (text) entries.push('#' + e.seq + '  ' + text);
    }
    return entries;
  }

  private planPreview: string = '';
  private planScope: string = '';
  private planningSignal?: RequestSignal;

  discardPlan(): void {
    this.reviewDraft = '';
    this.planPreview = '';
    this.planScope = '';
    this.planningSignal?.cancel();
  }

  private planAvailable(session: string, route: string): boolean {
    return !!this.provider && !!this.notebook && !!this.jobStore && this.active && this.foreground && this.ready &&
      this.delegateEnabled && !this.selected && !this.unresolved && !this.chat.running && session === this.chat.session &&
      route === this.route && (!!this.destination || this.provider instanceof LocalDemo);
  }

  private approvedCopy(plan: ProposedPlan, grant?: CopyGrant): string {
    if (!grant) return '';
    const role = plan.items[grant.index]?.role;
    if (!this.filesEnabled || plan.items.length + 3 > plan.brief.maxCalls || !Number.isInteger(grant.index) || (role !== 'analyst' && role !== 'reviewer') ||
      !this.names.includes(grant.name)) throw new Error('Read not allowed');
    const text = this.readDocument(grant.name);
    if (!text || text.length > 2000 || textDigest(text) !== grant.digest) throw new Error('Copy changed');
    return text;
  }

  private verifyLink(link?: PlanLink): void {
    if (!link) return;
    const source = this.jobStore?.list(sessionKey(this.id()), false).find((item: JobGroup) =>
      item.operation === link.operation);
    if (!source || !linkable(source, this.route, '') || delivery(source) !== link.text) throw new Error('Invalid dependency');
  }

  private previousPlan(operation: string): JobGroup | undefined {
    if (!operation) return undefined;
    const group = this.jobStore?.list(sessionKey(this.id()), false).find((item: JobGroup) =>
      item.operation === operation && item.route === this.route);
    if (!group || !group.steps.every((step: JobStep) => step.status === 'completed') || !group.findings || replanStop(group)) {
      throw new Error('Missing parent');
    }
    return group;
  }

  async draftPlan(session: string, route: string, goal: string, criteria: string, calls: number,
    tokens: number, parent: string = '', prior: string = '', link?: PlanLink): Promise<ProposedPlan> {
    const previous = this.previousPlan(parent);
    this.verifyLink(link);
    const provider = this.provider;
    if (!provider || !this.planAvailable(session, route) || (previous ? priorText(previous) : '') !== prior || (link && link.operation === parent)) {
      throw new Error('Source changed');
    }
    this.discardPlan();
    const brief = makeBrief(goal, criteria, prior, parent, calls, tokens);
    if (link) brief.link = { operation: link.operation, text: link.text };
    const signal = new RequestSignal();
    this.planningSignal = signal;
    this.chat.running = true;
    const timeout = setTimeout(() => signal.cancel(), 90000);
    try {
      const stopped = new Promise<never>((resolve, reject) => {
        signal.onCancel(() => reject(new Error('Cancelled')));
      });
      const value = await Promise.race([proposePlan(brief, provider, signal), stopped]);
      if (signal.isCancelled() || session !== this.chat.session || !this.foreground || !this.active ||
        this.route !== route || provider !== this.provider) throw new Error('Plan expired');
      if (previous) {
        const trail = previous.plan?.trail;
        value.trail = { round: (trail?.round ?? 1) + 1, calls: pathCalls(previous),
          tokens: pathTokens(previous), last: delivery(previous) };
      }
      this.planPreview = JSON.stringify(value);
      this.planScope = JSON.stringify([session, route]);
      return value;
    } finally {
      clearTimeout(timeout);
      this.planningSignal = undefined;
      this.chat.running = false;
    }
  }

  async approvePlan(session: string, route: string, preview: ProposedPlan, grant?: CopyGrant, chosen?: StepModel): Promise<void> {
    const previous = this.previousPlan(preview.brief.parent);
    this.verifyLink(preview.brief.link);
    this.approvedCopy(preview, grant);
    if (chosen) {
      if (!Number.isInteger(chosen.step) || !preview.items[chosen.step]) throw new Error('Invalid step');
      this.boundProvider(chosen.role);
    }
    if (grant && !(chosen?.step === grant.index ? chosen.role.tools : this.toolsSupported)) throw new Error('Tools unavailable');
    const provider = this.provider;
    const book = this.notebook;
    if (!book || !provider || !this.planAvailable(session, route) || !this.planPreview ||
      this.planScope !== JSON.stringify([session, route]) || JSON.stringify(preview) !== this.planPreview ||
      (previous ? priorText(previous) : '') !== preview.brief.prior || Date.now() - preview.proposed > 300000 ||
      preview.planningTokens >= preview.brief.tokenLimit) throw new Error('Plan changed');
    const plan = JSON.parse(this.planPreview) as ProposedPlan;
    this.discardPlan();
    const group = plannedGroup(sessionKey(this.id()), route, 'plan-' + util.generateRandomUUID(), plan);
    if (chosen) group.stepModel = JSON.parse(JSON.stringify(chosen)) as StepModel;
    if (grant) group.grant = { index: grant.index, name: grant.name, digest: grant.digest };
    if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
      this.title = '动态规划';
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    this.recordJobs(group, true);
    await this.runJobs(group, provider, false);
  }

  private reviewDraft: string = '';
  private reviewUntil: number = 0;

  private canReview(group: JobGroup): boolean {
    return !!this.jobStore && this.groups.includes(group) && group.scope === sessionKey(this.id()) &&
      this.route === group.route && this.active && this.foreground && this.ready && !this.unresolved &&
      !this.chat.running && !this.selected && !Workspace.activePlans.has(group.operation);
  }

  acceptPlan(group: JobGroup): boolean {
    if (!this.jobStore || !this.canReview(group) || !mayAccept(group)) return false;
    try {
      this.jobStore.review(group);
      this.groups = this.jobStore.list(group.scope, true);
      this.jobNotice = '已确认验收，依据与终稿已保存在本会话。';
      return true;
    } catch (e) {
      this.jobNotice = '计划已变化，请重新进入会话核对。';
      return false;
    }
  }

  previewRevision(group: JobGroup, index: number, task: string): RevisionDraft {
    this.reviewDraft = '';
    if (!this.canReview(group) || !this.delegateEnabled) throw new Error('Unavailable');
    const edit = planEdit(group, index, task);
    this.reviewDraft = JSON.stringify(edit);
    this.reviewUntil = Date.now() + 300000;
    return edit;
  }

  async approveRevision(group: JobGroup, edit: RevisionDraft): Promise<void> {
    const model = this.provider;
    const store = this.jobStore;
    if (!store || !model || !this.canReview(group) || !this.delegateEnabled || Date.now() >= this.reviewUntil ||
      this.reviewDraft !== JSON.stringify(edit)) throw new Error('Expired revision');
    this.reviewDraft = '';
    if (group.stepModel && edit.affected.includes(group.stepModel.step)) this.boundProvider(group.stepModel.role);
    const next = store.review(group, edit);
    this.groups = store.list(group.scope, true);
    await this.runJobs(next, model, true);
  }

  private recordJobs(group: JobGroup, create: boolean): void {
    if (!this.jobStore || group.scope !== sessionKey(this.id())) throw new Error('Task unavailable');
    if (create) this.jobStore.add(group);
    else this.jobStore.save(group);
    if (!this.active) return;
    // 每次发布独立快照，避免刚完成的步骤被较晚的并发回调覆盖。
    const snapshot = JSON.parse(JSON.stringify(group)) as JobGroup;
    let prior = this.groups.filter((g: JobGroup) => g.operation !== group.operation);
    if (create && prior.length >= 10) {
      const retained = this.jobStore.list(group.scope, false).map((item: JobGroup) => item.operation);
      prior = prior.filter((item: JobGroup) => retained.includes(item.operation));
    }
    this.groups = [snapshot].concat(prior).slice(0, 10);
    this.progress = '子任务 · ' + progressText(snapshot);
  }

  canResume(group: JobGroup): boolean {
    return this.active && this.foreground && this.ready && !this.chat.running && !this.unresolved &&
      group.scope === sessionKey(this.id()) && group.route === this.route && !budgetReached(group) && this.delegateEnabled && !this.selected && !awaitingSummary(group) &&
      (!!this.destination || this.provider instanceof LocalDemo) && group.steps.some((s: JobStep) => s.status !== 'completed');
  }

  private children: RequestSignal[] = [];
  private runningRound: string = '';

  stopParticipant(group: JobGroup, index: number): void {
    if (this.runningRound === group.operation && (group.plan || (group.roundtable && (index === 0 || index === 1))) &&
      group.steps[index]?.status === 'running') this.children[index]?.cancel();
  }

  @Trace roleProfiles: RoleBinding[] = [];
  private runningGroup?: JobGroup;

  private roleVault(index: number): ModelVault {
    if (![0, 1, 2].includes(index)) throw new Error('Invalid role');
    return new ModelVault(JSON.stringify([this.owner, 'round-role', index]));
  }

  private rememberRole(index: number, route?: ModelRoute): void {
    const list = this.roleProfiles.filter((m: RoleBinding) => m.index !== index);
    if (route) list.push({ index, key: routeKey(route), provider: route.provider, protocol: route.protocol, label: route.model, endpoint: route.baseURL, tools: route.tools });
    this.roleProfiles = list;
  }

  async configureRole(index: number, route?: ModelRoute, token: string = ''): Promise<void> {
    if (!this.ready || !this.active || !this.foreground || this.chat.running) throw new Error('Unavailable');
    const vault = this.roleVault(index);
    if (route) await vault.save(route, token);
    else await vault.forget();
    this.rememberRole(index, route);
  }

  private boundProvider(bound: RoleBinding): Provider {
    const index = bound.index;
    const saved = this.roleProfiles.find((item: RoleBinding) => item.index === index);
    if (!this.destination || !saved || bound.key !== saved.key ||
      bound.label !== saved.label || bound.endpoint !== saved.endpoint || bound.tools !== saved.tools ||
      bound.protocol !== saved.protocol || bound.provider !== saved.provider) {
      throw new Error('Role changed');
    }
    const route: ModelRoute = { provider: saved.provider, protocol: saved.protocol, baseURL: saved.endpoint,
      model: saved.label, tools: saved.tools };
    if (routeKey(route) !== bound.key) throw new Error('Invalid route');
    return this.roleVault(index).client(route);
  }

  private roleProviders(group: JobGroup, fallback: Provider): Provider[] {
    const result: Provider[] = [fallback, fallback, fallback];
    const seen = new Set<number>();
    for (const bound of group.roundtable?.models ?? []) {
      const index = bound.index;
      if (seen.has(index)) throw new Error('Duplicate role');
      seen.add(index);
      result[index] = this.boundProvider(bound);
    }
    return result;
  }

  private roundMaterials(group: JobGroup): string[] {
    const copies = ['', '', ''];
    group.steps.forEach((step: JobStep, index: number) => {
      const grant = step.copy ?? (group.grant?.index === index ? group.grant : undefined);
      if (!grant || step.reads || step.follow || step.status === 'completed') return;
      const model = group.roundtable?.models?.find((m: RoleBinding) => m.index === index);
      if (index > 1 || grant.index !== index || !(model?.tools ?? this.toolsSupported) ||
        !this.filesEnabled || !this.names.includes(grant.name)) throw new Error('Copy not allowed');
      const text = this.readDocument(grant.name);
      if (!text.trim() || text.length > 2000 || textDigest(text) !== grant.digest) throw new Error('Copy changed');
      copies[index] = text;
    });
    return copies;
  }

  pauseJobs(reason: string = '手动暂停'): void {
    if (this.runningGroup?.roundtable || this.runningGroup?.fork) this.runningGroup.pause = reason;
    this.recovery?.cancel();
  }

  private checkBound(group: JobGroup): void {
    const id = group.roundtable?.changeId;
    if (id && (!this.filesEnabled || this.currentRevision()?.group || this.currentChangeId() !== id)) throw new Error('Changed patch');
  }

  async startRound(session: string, route: string, options: Roundtable, grant?: CopyGrant, additional?: CopyGrant): Promise<void> {
    const model = this.provider;
    const book = this.notebook;
    if (!model || !book || !this.planAvailable(session, route)) throw new Error('Unavailable');
    const group = roundGroup(sessionKey(this.id()), route, 'round-' + util.generateRandomUUID(), options);
    if (group.roundtable) {
      if (options.changeId !== undefined) {
        if (!options.changeId) throw new Error('Missing patch');
        group.roundtable.changeId = options.changeId;
        this.checkBound(group);
      }
      if (options.models?.length) {
        group.roundtable.models = options.models.map((m: RoleBinding): RoleBinding => ({
          index: m.index, key: m.key, label: m.label, endpoint: m.endpoint, provider: m.provider, protocol: m.protocol, tools: m.tools
        }));
      }
    }
    for (const entry of [grant, additional]) {
      if (!entry) continue;
      if (![0, 1].includes(entry.index) || group.steps[entry.index].copy) throw new Error('Invalid role');
      group.steps[entry.index].copy = { index: entry.index, name: entry.name, digest: entry.digest };
    }
    if (2 + group.steps.filter((s: JobStep) => !!s.copy).length + 1 > options.maxCalls) throw new Error('Insufficient budget');
    this.roleProviders(group, model);
    this.roundMaterials(group);
    if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
      this.title = '并行会审';
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    this.recordJobs(group, true);
    await this.runJobs(group, model, false);
  }

  async continueRound(request: JobGroup, index: number, question: string = ''): Promise<void> {
    const model = this.provider;
    if (!model || !this.planAvailable(this.chat.session, request.route) || !this.groups.includes(request) ||
      Workspace.activePlans.has(request.operation)) throw new Error('Unavailable');
    const group = this.jobStore?.list(sessionKey(this.id()), false).find((g: JobGroup) => g.operation === request.operation);
    if (!group || JSON.stringify(group) !== JSON.stringify(request)) throw new Error('Round changed');
    this.checkBound(group);
    this.roleProviders(group, model);
    advanceRound(group, index, question);
    await this.runJobs(group, model, false);
  }

  async startReview(session: string, route: string, target: string, criteria: string, words: string = ''): Promise<void> {
    const book = this.notebook;
    const model = this.provider;
    if (!book || !model || !this.jobStore || !this.active || !this.foreground || !this.ready || !this.delegateEnabled ||
      this.selected || this.unresolved || this.chat.running || session !== this.chat.session || route !== this.route ||
      (!this.destination && !(model instanceof LocalDemo))) throw new Error('Review unavailable');
    const group = createGroup(sessionKey(this.id()), this.route, 'review-' + util.generateRandomUUID(), reviewPlan(target, criteria));
    group.required = reviewTerms(words);
    if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
      this.title = '目标验收';
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    this.recordJobs(group, true);
    await this.runJobs(group, model, false);
  }

  async forkJobs(request: JobGroup, through: number, strategy: string, binding?: RoleBinding): Promise<string> {
    const store = this.jobStore;
    const provider = this.provider;
    if (!store || !provider || !this.groups.includes(request) || !this.planAvailable(this.chat.session, request.route) ||
      Workspace.activePlans.has(request.operation)) throw new Error('Checkpoint unavailable');
    const parent = store.list(sessionKey(this.id()), true).find((g: JobGroup) => g.operation === request.operation);
    if (!parent || JSON.stringify(parent) !== JSON.stringify(request)) throw new Error('Stale checkpoint');
    const saved = binding ? this.roleProfiles.find((item: RoleBinding) => item.index === binding.index) : undefined;
    if (binding) {
      if (!saved || !this.destination) throw new Error('Missing branch model');
      this.boundProvider(binding);
    }
    const target = saved ? saved.label + ' · ' + saved.endpoint :
      this.chat.model + (this.destination ? ' · ' + this.destination : '');
    const child = forkGroup(parent, 'fork-' + util.generateRandomUUID(), through, strategy, target, saved);
    this.recordJobs(child, true);
    await this.runJobs(child, provider, false);
    return child.operation;
  }

  chooseDelivery(request: JobGroup): void {
    if (!this.jobStore || !this.ready || !this.active || !this.foreground || this.chat.running ||
      this.selected || this.unresolved || !this.groups.includes(request) || request.scope !== sessionKey(this.id())) {
      throw new Error('Unavailable');
    }
    this.groups = this.jobStore.choose(request);
    this.jobNotice = '已选定交付，可在执行树中加入草稿。';
  }

  appendDelivery(request: JobGroup): boolean {
    if (!this.jobStore || !request.chosen || this.chat.running || !this.active || !this.ready || this.selected ||
      !this.foreground || !this.groups.includes(request) || request.scope !== sessionKey(this.id())) return false;
    const node = this.jobStore.list(request.scope, false).find((g: JobGroup) => g.operation === request.operation);
    if (!node?.chosen || JSON.stringify(node) !== JSON.stringify(request)) return false;
    const draft = (this.chat.draft + '\n参考资料（选定交付）\n' + treeOutput(node)).trim();
    if (draft.length > 30000) return false;
    this.chat.draft = draft;
    return true;
  }

  async resumeJobs(request: JobGroup): Promise<void> {
    const store = this.jobStore;
    const model = this.provider;
    if (!store || !model || !this.canResume(request) || !this.groups.includes(request)) return;
    const group = store.list(sessionKey(this.id()), true).find((g: JobGroup) => g.operation === request.operation);
    if (!group || JSON.stringify(group) !== JSON.stringify(request)) {
      this.jobNotice = '任务状态已变化，请重新进入会话后核对。';
      return;
    }
    await this.runJobs(group, model, true);
  }

  private static activePlans: Set<string> = new Set<string>();

  private async runJobs(group: JobGroup, model: Provider, retry: boolean): Promise<void> {
    const signal = new RequestSignal();
    let copy = '';
    let providers: Provider[] = [];
    let materials: string[] = [];
    let engine = model;
    if (group.plan || group.roundtable || group.fork) {
      try {
        if (group.stepModel && group.steps[group.stepModel.step]?.status !== 'completed') {
          providers = group.steps.map(() => model);
          providers[group.stepModel.step] = this.boundProvider(group.stepModel.role);
        }
        if (group.fork?.binding) engine = this.boundProvider(group.fork.binding);
        if (group.roundtable) {
          this.checkBound(group);
          providers = this.roleProviders(group, model);
          materials = this.roundMaterials(group);
        }
        else if (group.plan && group.grant && !group.steps[group.grant.index].reads && group.steps[group.grant.index].status !== 'completed') {
          copy = this.approvedCopy(group.plan, group.grant);
        }
      } catch (err) {
        this.jobNotice = '请核对角色模型、文件开关、变更集或授权副本。';
        return;
      }
      if (Workspace.activePlans.has(group.operation)) {
        this.jobNotice = '该计划仍在其他窗口运行。';
        return;
      }
      Workspace.activePlans.add(group.operation);
    }
    if (group.roundtable || group.plan) {
      this.runningRound = group.operation;
      this.children = group.steps.map(() => new RequestSignal());
    }
    const detach = signal.onCancel(() => this.children.forEach((child: RequestSignal) => child.cancel()));
    this.runningGroup = group;
    this.recovery = signal;
    this.resuming = true;
    this.chat.running = true;
    this.jobNotice = '';
    const timer = setTimeout(() => this.pauseJobs('执行超时'), 240000);
    try {
      const aborted = new Promise<number>((resolve, reject) => {
        signal.onCancel(() => reject(new Error('Cancelled')));
      });
      await Promise.race([aborted, executeGroup(group, engine, signal,
        (value: JobGroup) => this.recordJobs(value, false), retry, copy, this.children, providers, materials)]);
      this.jobNotice = awaitingSummary(group) ? '两份意见已就绪，请核对后决定是否汇总。' : group.plan ? planStatus(group) : group.steps.every((s: JobStep) => s.status === 'completed') ?
        (gaps(group).length ? '自动修订已停止，仍有缺项，请人工复核。' : '任务已完成。可将结果加入草稿，检查后再发送。') : '仍有未完成的步骤，请检查模型连接。';
    } catch (err) {
      this.jobNotice = signal.isCancelled() ? '已停止，保留已完成的结果。' : '执行失败，请重新进入会话检查进度。';
    } finally {
      clearTimeout(timer);
      this.runningGroup = undefined;
      this.recovery = undefined;
      detach();
      this.children = [];
      this.runningRound = '';
      if (group.plan || group.roundtable || group.fork) Workspace.activePlans.delete(group.operation);
      this.resuming = false;
      this.chat.running = false;
      this.progress = '';
    }
  }

  appendResults(request: JobGroup, finalOnly: boolean = false): boolean {
    if (this.chat.running || !this.active || !this.foreground || !this.groups.includes(request) ||
      request.scope !== sessionKey(this.id()) || this.selected ||
      !request.steps.every((s: JobStep) => s.status === 'completed')) return false;
    if (finalOnly && !request.plan && !request.roundtable && request.steps[3]?.spec.role !== 'editor') return false;
    const result = finalOnly ? delivery(request) : jobResult(request);
    const draft = (this.chat.draft + '\n参考资料（子任务结果）\n' + result).trim();
    if (draft.length > 30000) return false;
    this.chat.draft = draft;
    return true;
  }

  private cards?: MemoryBook;
  @Trace historyBudget: number = 8192;
  @Trace retryRequests: boolean = true;
  @Trace recoverContext: boolean = true;

  private protections(): RecoveryPolicy {
    return { retries: this.retryRequests ? 2 : 0, delayMs: 2000, recoverContext: this.recoverContext,
      toolTimeoutMs: 120000, repeatThreshold: 3 };
  }

  changeProtection(retry: boolean, context: boolean): void {
    if (!this.ready || this.chat.running || !this.runtime) return;
    this.retryRequests = retry;
    this.recoverContext = context;
    this.runtime.setRecovery(this.protections());
  }

  prepareDemo(context: boolean): boolean {
    if (!this.canSwitchModel() || this.destination || this.goal || !(this.provider instanceof LocalDemo)) return false;
    this.chat.draft = context ? '演示上下文超限' : '演示请求恢复';
    return true;
  }

  private summaryRuntime(session: string): Harness {
    if (session !== this.chat.session || !this.runtime || !this.ready || !this.active || !this.foreground ||
      this.chat.running || this.sharing || this.unresolved || this.selected) throw new Error('Summary unavailable');
    return this.runtime;
  }

  summaryView(session: string, rounds: number): SummaryView {
    const runtime = this.summaryRuntime(session);
    const id = this.id();
    const data = runtime.inspectSummaries(id, rounds);
    return { session, key: sessionKey(id), route: this.route, pins: this.pinStore().list(), book: data.book, plan: data.plan, sources: data.sources };
  }

  private checkSummary(view: SummaryView): Harness {
    const runtime = this.summaryRuntime(view.session);
    if (this.route !== view.route || sessionKey(this.id()) !== view.key || this.turnBudget ||
      view.book.seq !== view.plan.seq) throw new Error('Review summary again');
    return runtime;
  }

  private pinStore(): SummaryPins {
    if (!this.notebook) throw new Error('Missing database');
    return new SummaryPins(this.notebook.db, sessionKey(this.id()));
  }

  private checkedPins(view: SummaryView): SummaryPins {
    const store = this.pinStore();
    if (JSON.stringify(store.list()) !== JSON.stringify(view.pins)) throw new Error('Pins changed');
    return store;
  }

  markSummary(view: SummaryView, part: SummaryPart, phrase: string, conflict: string): void {
    const runtime = this.checkSummary(view);
    const current = runtime.inspectSummaries(this.id(), view.plan.rounds);
    if (current.book.seq !== view.book.seq) throw new Error('History changed');
    this.checkedPins(view).add(current, part, phrase, conflict);
  }

  unmarkSummary(view: SummaryView, id: string): void {
    this.checkSummary(view);
    this.checkedPins(view).remove(id);
  }

  reviseHistory(view: SummaryView, text: string, acceptWarnings: boolean): number {
    const runtime = this.checkSummary(view);
    const active = runtime.summaries(this.id());
    const version = active.versions.find((v: SummaryVersion) => v.answer === active.active);
    const pins = this.checkedPins(view).list();
    if (!version || active.active !== view.book.active || (!acceptWarnings && summaryWarningCount(pins, version.through, text))) {
      throw new Error('Review pending');
    }
    const answer = runtime.reviseSummary(this.id(), version.answer, view.book.seq, text);
    this.notebook?.bind(view.key, '');
    return answer;
  }

  private summaryWarning(runtime: Harness): string {
    const pins = this.pinStore().list();
    if (!pins.length) return '';
    const book = runtime.summaries(this.id());
    const current = book.versions.find((v: SummaryVersion) => v.answer === book.active);
    const count = current ? summaryWarningCount(pins, current.through, current.text) : 0;
    return count ? '摘要有 ' + count + ' 项待核对，请打开「文件与记忆 → 分段摘要与版本」。' : '';
  }

  async compressHistory(view: SummaryView): Promise<void> {
    const runtime = this.checkSummary(view);
    if (!view.plan.calls) throw new Error('No new turns');
    this.chat.running = true;
    this.progress = '正在整理会话';
    try {
      const result = await runtime.summarizeSegments(this.id(), this.newKey(), view.plan.seq, view.plan.rounds);
      if (result.status !== 'completed') throw new Error('Summary failed');
      this.chat.notice = this.summaryWarning(runtime);
    } finally {
      this.waitingRetry = false;
      this.progress = '';
      this.chat.running = false;
    }
  }

  restoreHistory(view: SummaryView, answer: number): void {
    const runtime = this.checkSummary(view);
    // 旧版可能恢复未向当前在线服务发送过的原文，下次在线请求重新核对。
    runtime.restoreSummary(this.id(), answer, view.book.seq);
    this.notebook?.bind(view.key, '');
  }

  @Trace turnBudget?: TurnBudget;

  private textPrompt(input: string, hits: ReferenceHit[], omitGoal: boolean): string {
    let prompt = this.goal && !omitGoal ? '【会话目标】' + this.goal + '\n【本轮请求】' + input : input;
    for (const rule of this.activeRules) prompt += ruleBlock(rule.path, rule.text);
    return hits.length ? prompt + referencePrompt(hits) : prompt;
  }

  previewBudget(session: string, options: TurnBudget, hits: ReferenceHit[]): BudgetReport {
    const runtime = this.runtime;
    const input = this.chat.draft.trim();
    if (!runtime || this.chat.session !== session || !this.ready || !this.active || !this.foreground ||
      this.chat.running || this.imageData || this.selected || input === '/summary') throw new Error('Text only');
    const prompt = this.textPrompt(input, hits, options.omitGoal);
    const preview = runtime.previewText(this.id(), prompt, options);
    const draft = estimateTextTokens(input);
    const base = estimateTextTokens(this.textPrompt(input, [], options.omitGoal));
    const goal = this.goal && !options.omitGoal ? base - estimateTextTokens(this.textPrompt(input, [], true)) : 0;
    const citations: number[] = [];
    let previous = base;
    for (let i = 1; i <= hits.length; i++) {
      const current = estimateTextTokens(this.textPrompt(input, hits.slice(0, i), options.omitGoal));
      citations.push(current - previous);
      previous = current;
    }
    return { preview, draft, goal, citations, length: prompt.length };
  }

  applyBudget(session: string, options: TurnBudget, hits: ReferenceHit[], seq: number): void {
    const report = this.previewBudget(session, options, hits);
    if (!report.preview.fits || report.preview.seq !== seq || !this.setReferences(session, hits)) throw new Error('Review again');
    this.turnBudget = { maxTokens: options.maxTokens, omitGoal: options.omitGoal, omitHistory: options.omitHistory,
      omitTools: options.omitTools, expectedSeq: seq };
  }

  contextStatus(): string {
    const snapshot = this.runtime?.snapshot(this.id());
    return '历史正文约 ' + (snapshot?.estimatedHistoryTokens ?? 0) + ' / ' + this.historyBudget +
      ' Token · ' + (snapshot?.compactedTurns ?? 0) + ' 轮已裁剪';
  }

  setHistoryBudget(value: number): void {
    if (!this.cards || !this.runtime || !this.ready || !this.active || !this.foreground || this.chat.running) throw new Error('Busy');
    this.cards.setBudget(value);
    this.runtime.setHistoryTokens(value);
    this.historyBudget = value;
  }

  memories(): MemoryCard[] {
    return this.cards?.list() ?? [];
  }

  recommendedMemories(): ReferenceHit[] {
    if (!this.ready || !this.foreground || !this.active || this.chat.running || this.selected) return [];
    return recommendCards(this.memories(), this.goal + ' ' + this.chat.draft).map(memoryHit);
  }

  suggestions(): MemoryCard[] {
    const seen = new Set(this.memories().map((card: MemoryCard) => card.body));
    const values: MemoryCard[] = [];
    const db = this.notebook?.db;
    if (!db || !this.ready || this.selected) return values;
    const rows = db.querySqlSync('SELECT payload FROM harness_events WHERE scope=? AND instr(payload,?)>0 ORDER BY seq DESC LIMIT 60',
      [sessionKey(this.id()), '"kind":"user.accepted"']);
    try {
      while (values.length < 5 && rows.goToNextRow()) {
        const event = JSON.parse(rows.getString(0)) as Fact;
        if (event.kind !== 'user.accepted') continue;
        const card = suggestMemory(event.text, '用户消息 #' + event.seq);
        if (!card || seen.has(card.body)) continue;
        seen.add(card.body);
        values.push(card);
      }
    } finally { rows.close(); }
    return values;
  }

  changeMemory(session: string, before: MemoryCard, category: string, body: string, remove: boolean = false): void {
    if (!this.cards || !this.ready || !this.active || !this.foreground || this.chat.running ||
      session !== this.chat.session) throw new Error('Unavailable');
    this.cards.change(before, category, body, remove);
  }

  citeMemory(card: MemoryCard): boolean {
    const hit = memoryHit(card);
    return this.setReferences(this.chat.session, this.references.concat([hit]));
  }

  @Trace references: ReferenceHit[] = [];
  private library?: ReferenceLibrary;
  private reviewedPrompt: string = '';

  private contextLibrary(session: string): ReferenceLibrary {
    if (!this.library || !this.ready || !this.active || !this.foreground || this.chat.running || this.sharing ||
      this.selected || this.imageData || this.chat.session !== session) throw new Error('Context unavailable');
    return this.library;
  }

  projectContexts(session: string): ProjectContext[] {
    return this.contextLibrary(session).contexts();
  }

  saveProjectContext(session: string, name: string, hits: ReferenceHit[], includeDraft: boolean): void {
    const book = this.notebook;
    const library = this.contextLibrary(session);
    const key = sessionKey(this.id());
    const draft = includeDraft ? this.chat.draft : '';
    if (!book || !name.trim() || name.length > 40 || (!hits.length && !draft.trim()) || !library.valid(key, hits) ||
      library.contexts().length >= 12) throw new Error('Invalid selection');
    if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
      this.title = name.trim();
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    library.saveContext(key, util.generateRandomUUID(), name, hits, draft);
  }

  inspectContext(session: string, id: string): ContextPreview {
    return this.contextLibrary(session).inspect(sessionKey(this.id()), id);
  }

  updateContext(session: string, preview: ContextPreview): ContextPreview {
    this.contextLibrary(session).checked(sessionKey(this.id()), preview, true);
    return this.inspectContext(session, preview.saved.id);
  }

  loadContext(session: string, preview: ContextPreview, includeDraft: boolean): void {
    const hits = this.contextLibrary(session).checked(sessionKey(this.id()), preview, false);
    const draft = includeDraft ? preview.saved.draft : '';
    if (draft && this.chat.draft.trim() && draft !== this.chat.draft) throw new Error('Draft already exists');
    if ((!draft && !hits.length) || !this.setReferences(session, hits)) throw new Error('Source changed');
    if (draft) this.chat.draft = draft;
  }

  deleteContext(session: string, saved: ProjectContext): void {
    this.contextLibrary(session).deleteContext(saved);
  }

  locateCopy(session: string, version: ArtifactVersion, query: string, start: number): ReferenceHit | undefined {
    this.checkArtifact(session, version);
    return this.contextLibrary(session).locate(sessionKey(this.id()), version.name, query, start);
  }

  resultPage(session: string, hit: ReferenceHit, offset: number): ReferenceHit {
    return this.contextLibrary(session).outputPage(sessionKey(this.id()), hit, offset);
  }

  deleteResult(session: string, hit: ReferenceHit): void {
    this.contextLibrary(session).deleteOutput(sessionKey(this.id()), hit);
  }

  referenceChanged(session: string, hit: ReferenceHit): boolean {
    try { return !this.contextLibrary(session).valid(sessionKey(this.id()), [hit]); }
    catch (err) { return true; }
  }

  searchReferences(query: string, filter: string = 'all'): ReferenceHit[] {
    if (!this.ready || !this.active || !this.foreground || this.chat.running || !this.library) return [];
    return this.library.search(sessionKey(this.id()), query, filter);
  }

  setReferences(session: string, hits: ReferenceHit[]): boolean {
    if (session !== this.chat.session || !this.active || !this.foreground || this.chat.running ||
      !this.ready || this.sharing || !this.library) return false;
    try {
      if (!this.library.valid(sessionKey(this.id()), hits)) return false;
      this.references = JSON.parse(JSON.stringify(hits)) as ReferenceHit[];
      this.reviewedPrompt = '';
      this.chat.notice = '';
      return true;
    } catch (err) { return false; }
  }

  private checkReferences(): boolean {
    try {
      if (this.library?.valid(sessionKey(this.id()), this.references)) return true;
    } catch (err) {}
    this.sharing = '';
    this.reviewedPrompt = '';
    this.chat.notice = '引用已变化或无法读取，请移除后重新选择。';
    return false;
  }

  @Trace goal: string = '';

  organizeSession(id: string, title: string, folder: string, pinned: boolean): boolean {
    if (!this.active || !this.foreground || !this.ready || this.chat.running || !this.notebook ||
      !this.sessions.some((s: SessionSummary) => s.id === id) || !title.trim() || title.length > 80 ||
      folder.length > 24 || /[\u0000-\u001f]/.test(title + folder)) return false;
    const scope: SessionId = { account: this.account, workspace: this.group, session: id };
    try {
      this.notebook.organize(sessionKey(scope), this.owner, title.trim(), folder.trim(), pinned);
      this.sessions = this.notebook.list(this.owner);
      if (this.chat.session === id) this.title = title.trim();
      return true;
    } catch (err) { return false; }
  }

  moveSession(id: string, step: number): boolean {
    const book = this.notebook;
    const target = this.sessions.find((s: SessionSummary) => s.id === id);
    if (!target || !book || !this.active || !this.foreground || !this.ready || this.chat.running ||
      !Number.isSafeInteger(step)) return false;
    const rows = this.sessions.filter((s: SessionSummary) => target.pinned ? s.pinned === true :
      !s.pinned && target.folder === s.folder);
    const from = rows.findIndex((s: SessionSummary) => s.id === id);
    const to = Math.max(0, Math.min(rows.length - 1, from + step));
    if (step && to === from) return false;
    rows.splice(from, 1);
    rows.splice(to, 0, target);
    try {
      book.db.beginTransaction();
      try {
        rows.forEach((s: SessionSummary, i: number) => {
          const key = sessionKey({ account: this.account, workspace: this.group, session: s.id });
          if (step === 0) book.db.executeSync('DELETE FROM hh_chat_order WHERE scope=?', [key]);
          else book.db.executeSync('INSERT OR REPLACE INTO hh_chat_order VALUES(?,?)', [key, i]);
        });
        book.db.commit();
      } catch (err) { book.db.rollBack(); return false; }
      this.sessions = book.list(this.owner);
      return true;
    } catch (err) { return false; }
  }

  private canSwitchModel(): boolean {
    return this.ready && this.foreground && this.active && !this.chat.running && !this.unresolved &&
      !this.sharing && !this.remoteReview && !this.chat.awaiting && !this.chat.draft && !this.references.length &&
      !this.imageData && !this.selected && !this.turnBudget && !this.activeRules.length;
  }

  async quickModel(saved: boolean): Promise<void> {
    if (!this.canSwitchModel()) return;
    const session = this.chat.session;
    try {
      if (!saved) {
        if (!this.enableDemo) return;
        await this.connect(new LocalDemo(), '本地演示', this.toolEnabled);
        return;
      }
      const profile = await this.vault.route();
      if (!this.canSwitchModel() || this.chat.session !== session) return;
      if (!profile) throw new Error('No profile');
      await this.connect(this.vault.client(profile), profile.model, profile.tools && (profile.meeting ?? true), profile);
    } catch (err) {
      this.chat.notice = '切换失败，请到模型与工具检查已保存的配置。';
    }
  }

  // 原消息不可变。仅取回用户的文本，原附件、扩展、资料和任何授权均不随之恢复。
  prepareQuestion(lineId: string, again: boolean): boolean {
    if (!this.active || !this.foreground || !this.ready || this.chat.running || this.unresolved ||
      this.sharing || this.remoteReview || this.chat.awaiting || this.chat.draft || this.selected ||
      this.imageData || this.references.length || this.activeRules.length || this.turnBudget || !this.runtime) return false;
    const rows = this.runtime.readAfter(this.id());
    const index = rows.findIndex((e: Fact) => e.turn + '/' + e.seq === lineId);
    if (index < 0 || rows[index].kind !== (again ? 'assistant.completed' : 'user.accepted')) return false;
    const turn = rows[index].turn;
    const events = rows.filter((e: Fact) => e.turn === turn);
    const question = events.find((e: Fact) => e.kind === 'user.accepted');
    if (!question || !turn || (again && events.some((e: Fact) => e.kind === 'tool.requested'))) return false;
    const input = question.text;
    if (!reusableInput(input)) return false;
    this.chat.draft = input;
    this.chat.notice = '';
    return true;
  }

  trace(): TraceTurn[] {
    if (!this.runtime || !this.ready || !this.active || !this.foreground) return [];
    return traceTurns(this.runtime.readAfter(this.id()));
  }

  searchChats(text: string): string[] {
    if (!text.trim() || !this.active) return [];
    try { return this.messages?.titles(text.trim().slice(0, 120)) ?? []; }
    catch (err) { return []; }
  }

  setGoal(value: string): void {
    const book = this.notebook;
    if (!this.active || !this.foreground || !book || !this.ready || !this.route || this.chat.running ||
      value.length > 600 || value.includes('\u0000')) throw new Error('Goal unavailable');
    const goal = value.trim();
    const key = sessionKey(this.id());
    if (goal) {
      if (!this.sessions.some((row: SessionSummary) => row.id === this.chat.session)) {
        this.title = goal.slice(0, 30);
        book.touch(this.id(), this.owner, this.title);
        this.sessions = book.list(this.owner);
      }
      book.db.executeSync('INSERT OR REPLACE INTO hh_goals VALUES(?,?,?)', [key, this.route, goal]);
    } else book.db.executeSync('DELETE FROM hh_goals WHERE scope=? AND route=?', [key, this.route]);
    this.goal = goal;
  }

  @Trace imageData: string = '';
  @Trace imageName: string = '';
  @Trace autoSummary: boolean = false;
  @Trace visionAvailable: boolean = false;
  @Trace screenAvailable: boolean = false;
  @Trace computer: boolean = false;
  @Trace authorizingComputer: boolean = false;
  private desktopSharing?: DesktopSharing;
  private shareSession: string = '';
  private shareRoute: string = '';

  @Trace observing: boolean = false;
  @Trace windowPreview: string = '';
  @Trace windowScope: string = '';
  @Trace canGuide: boolean = false;
  @Trace guideHint: string = '';
  @Trace guideProgress: string = '';
  @Trace guideLabel: string = '';
  @Trace guidePoint?: ScreenPoint;
  @Trace guideRatio: number = 1;
  private desktopFrame?: DesktopFrame;
  private guide?: DesktopGuide;
  private screenRequest?: RequestSignal;
  private windowPrompt: string = '';
  private computerTurns: RecentDesktopTurn[] = [];
  private computerSession: string = '';
  private computerRoute: string = '';
  private windowSession: string = '';
  private windowRoute: string = '';
  private windowUntil: number = 0;
  private windowExpiry: number = -1;

  private canObserve(): boolean {
    const client = this.provider;
    return this.active && this.foreground && this.ready && this.screenAvailable && !this.selected &&
      !this.chat.running && !this.unresolved && !this.imageData && !this.turnBudget && !this.sharing &&
      !this.remoteReview && !this.references.length && !this.activeRules.length && !this.chat.awaiting &&
      client instanceof LLM && client.imageInput === true && client.model === this.chat.model &&
      client.baseURL === this.destination.replace(/\/+$/, '');
  }

  async setComputer(enabled: boolean, context?: common.UIAbilityContext): Promise<void> {
    if (!enabled) { this.stopScreen(); return; }
    if (this.authorizingComputer || this.computer) return;
    if (!context || !this.canObserve()) {
      this.chat.notice = '请使用支持图片的主模型，并移除附件、引用和本轮设置。';
      return;
    }
    this.chat.notice = '';
    const grant: DesktopSharing = new DesktopSharing(() => {
      if (this.desktopSharing !== grant) return;
      const pending = this.authorizingComputer;
      this.stopScreen();
      this.chat.notice = pending ? '未获得屏幕共享权限，电脑使用未开启。' : '主屏共享已结束，电脑使用已关闭。';
    });
    this.desktopSharing = grant;
    this.shareSession = this.chat.session;
    this.shareRoute = this.route;
    this.authorizingComputer = true;
    try {
      await grant.authorize(context);
      if (this.desktopSharing !== grant) return;
      if (!grant.active || !this.canObserve() || this.shareSession !== this.chat.session || this.shareRoute !== this.route) {
        this.stopScreen();
        return;
      }
      this.authorizingComputer = false;
      this.computer = true;
    } catch (error) {
      if (this.desktopSharing !== grant) return;
      this.stopScreen();
      this.chat.notice = '主屏共享未启动，请检查系统授权。';
    }
  }

  private matchesWindow(): boolean {
    return this.computer && this.canObserve() && this.windowSession === this.chat.session &&
      this.windowRoute === this.route && this.windowPrompt === this.chat.draft.trim();
  }

  @Trace pcReview?: PcReview;
  @Trace pcProgress: string = '';
  @Trace pcCompletion: string = '';
  private pcSequence: number = 0;
  private pcTask?: PcTask | ScreenTask;
  private pcReply?: (allowed: boolean) => void;
  private pcTimer: number = -1;

  private pcAsk(task: PcTask | ScreenTask, step: number, title: string, details: string, button: string, progress: string,
    expiresAt: number, preview?: ClickPreview, identity?: string): Promise<boolean> {
    if (task !== this.pcTask || !this.matchesWindow() || this.pcReply || Date.now() >= expiresAt) {
      return Promise.resolve(false);
    }
    const ticket: PcReview = {
      id: ++this.pcSequence, step, title, details, button, progress, expiresAt, preview, identity };
    this.pcReview = ticket;
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      this.pcReply = resolve;
      this.pcTimer = setTimeout(() => {
        if (this.pcReview === ticket) this.discardWindow();
      }, Math.max(0, expiresAt - Date.now()));
    });
  }

  answerPc(ticket: PcReview, allowed: boolean): void {
    if (this.pcReview !== ticket || !this.pcReply) return;
    const reply = this.pcReply;
    this.pcReply = undefined;
    this.pcReview = undefined;
    clearTimeout(this.pcTimer);
    this.pcTimer = -1;
    this.pcProgress = ticket.progress;
    const accepted = allowed && this.matchesWindow() && Date.now() < ticket.expiresAt;
    reply(accepted);
  }

  private windowNotice(error: Error, sent: boolean): string {
    const reason = error.message;
    if (reason === 'Dock') return '无法确认主屏底部的应用中心入口，请检查任务栏是否可见。';
    if (reason === 'Center name') return '应用中心当前页没有唯一可辨认的同名图标。请核对完整名称，或手动打开应用。';
    if (reason === 'Center window') return '已点击图标，未能核实目标窗口。请检查应用是否已打开，未重复点击。';
    if (reason === 'Center changed') return '应用中心已变化，未点击应用图标。';
    if (sent) {
      const lead = reason === 'No motion' || reason === 'Direction' ?
        '无法确认滚动方向，可能已到边界或窗口中心无法滚动。' :
        reason === 'Declined' ? '已停止后续步骤，之前的操作可能已执行。' :
          '窗口操作已停止，部分操作可能已执行。';
      return lead + '请核对目标窗口，不会自动重试。';
    }
    if (reason === 'Search answer' || reason === 'Search loop') return '无法确认下一步与查找目标一致，已停止。请核对目标文字和当前窗口。';
    if (reason === 'Declined') return '已取消本次操作。';
    if (reason === 'Selection') return '无法确定目标窗口。请把内容完整显示在主屏上，或指定窗口标题查找。';
    if (reason === 'Too many windows') return '可见窗口过多，请收起无关窗口或指定窗口标题。';
    if (reason === 'No unique window') return '请检查窗口标题是否完全一致，并只保留一个同名窗口。';
    if (reason === 'Covered' || reason === 'Ambiguous' || reason === 'Pixels') {
      return '无法区分目标窗口或窗口被遮挡。请将它和工作台并排，必要时调整窗口大小。';
    }
    if (reason === 'Label' || reason === 'Outside') return '未找到唯一且可操作的文字控件，请核对控件名称。';
    if (reason === 'Changed') return '窗口画面或位置已改变，未执行操作。';
    if (reason === 'Permission' || reason === 'Denied') return '系统未授予权限，未执行操作。';
    return '未执行操作。请检查主屏共享、窗口位置及模型连接。';
  }

  private clickNotice(error: Error): string {
    if (error.message === 'Declined') return '已取消点击。';
    if (error.message === 'Covered') return '工具栏被遮挡，请将工作台与目标窗口并排。未执行点击。';
    if (error.message === 'Ambiguous') return '目标窗口与其他窗口大小相同或过小，请调整尺寸后重试。';
    if (error.message === 'No unique window') return '请只保留一个目标窗口，并让浏览器停在新标签页。';
    if (error.message === 'Permission' || error.message === 'Denied') return '系统未授予权限，未执行点击。';
    if (error.message === 'Cancelled' || error.message === 'Focus' || error.message === 'Changed') {
      return '任务已停止，窗口、焦点或共享状态可能已改变。未执行点击。';
    }
    return '无法可靠确认工具栏或控件位置，未执行点击。请检查目标窗口和模型连接。';
  }

  async runScreen(create: (signal: RequestSignal) => ScreenHost): Promise<void> {
    if (this.observing || this.windowPreview || !this.computer || !this.canObserve() || !(this.provider instanceof LLM)) return;
    const goal = this.chat.draft.trim();
    if (!goal || goal.startsWith('/') || goal.length > 480 || /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|data:image|base64/i.test(goal)) {
      this.chat.notice = '请用 480 字以内的单行文字描述本次任务。';
      return;
    }
    if (!this.desktopSharing?.active || this.shareSession !== this.chat.session || this.shareRoute !== this.route) {
      this.stopScreen();
      this.chat.notice = '主屏授权已失效，请重新打开电脑使用。';
      return;
    }
    const signal = new RequestSignal();
    const now = Date.now();
    const turns = this.computerSession === this.chat.session && this.computerRoute === this.route ?
      this.computerTurns.filter((item: RecentDesktopTurn) => now >= item.at && now < item.at + 600000) : [];
    const previous = turns.length ? turns[turns.length - 1].value : undefined;
    const earlier = turns.length > 1 ? turns.slice(0, -1).map((item: RecentDesktopTurn) => item.value) : undefined;
    const options: DesktopOptions = {
      previous, earlier,
      review: (title: string, details: string, button: string, preview?: ClickPreview): Promise<boolean> =>
        this.pcAsk(task, 1, title, details, button, '正在核实变更', Date.now() + 45000, preview)
    };
    const task: ScreenTask = new ScreenTask(this.provider, goal, create(signal), signal, options);
    if (task.modelDriven) options.sharing = this.desktopSharing;
    this.pcTask = task;
    this.screenRequest = signal;
    this.windowSession = this.chat.session;
    this.windowRoute = this.route;
    this.windowPrompt = goal;
    this.observing = true;
    this.pcCompletion = '';
    this.pcProgress = task.modelDriven ? '正在理解任务' : '等待本次任务授权';
    this.chat.notice = '';
    const valid = (): boolean => this.pcTask === task && this.matchesWindow() && !signal.isCancelled();
    try {
      if (task.invalidWindow) {
        this.chat.notice = /输入|键入|粘贴/.test(goal) ? '无法核对其他应用的输入框焦点，请在目标窗口手动输入。' :
          '试试「打开文件管理」或「分别查找活动时间和集合地点」。也可指定窗口标题和最多三步点击或滚动。';
        return;
      }
      if (!task.modelDriven) {
        const details = task.centerApp ?
          '从应用中心打开「' + task.centerApp + '」。只在本机比对当前页图标下的应用名称，可能将相似名称识别错。' +
          (task.windowSearch ? '\n核对窗口后继续查找「' + task.windowSearch + '」。允许自动点击相关栏目和滚动。请先隐藏敏感信息。' +
            '\n接收方　' + this.chat.model + ' · ' + this.destination +
            '\n最多发送 16 张目标窗口和控件裁图，合计最多 8 步。' : '\n只点击应用中心和应用图标，画面留在本机。') +
          '最长 2 分钟，可随时停止。' :
          task.autoWindows ?
          goal + '\n模型先看整个主屏，自行选择 ' + task.autoWindows.toString() + ' 个可见窗口，按目标进入目录、切换栏目或滚动。' +
          '请先隐藏敏感内容。无需逐步确认，可随时停止。' +
          '\n接收方　' + this.chat.model + ' · ' + this.destination +
          '\n主屏、窗口及控件裁图合计最多 16 张、8 步、2 分钟。对话只保存问题和文字结果。' :
          task.windowSearch ?
          '在「' + task.windowTitle + '」中查找「' + task.windowSearch + '」。将窗口与工作台并排，先隐藏敏感信息。' +
          '\n模型可自动进入目录、点击相关栏目、展开内容、滚动和修正路线，无需逐步确认。请勿用于敏感页面。' +
          '\n接收方　' + this.chat.model + ' · ' + this.destination +
          '\n按需发送窗口及控件裁图，最多 16 张、8 步、2 分钟。图片不写入对话，可随时停止。' :
          task.windowTitle ?
          '将「' + task.windowTitle + '」与工作台并排，隐藏敏感内容。系统未返回标题时，先在本机确认窗口。' +
          (task.windowImages ? '\n仅发送主屏上该窗口的完整可见画面，最多 ' + task.windowImages.toString() + ' 张，图片不写入对话。' +
            '\n接收方　' + this.chat.model + ' · ' + this.destination : '\n本次只滚动，图像留在本机，不调用模型。') +
          '\n共 ' + task.windowSteps.toString() + ' 步，每步先确认位置。最长 2 分钟。窗口权限可在系统设置中撤销。\n' + goal :
          task.action ?
          goal + '\n请将目标窗口和工作台并排。系统会申请窗口截图权限，用于本机核对。只发送主屏可见的目标工具栏，最多 2 张。请隐藏敏感标签，点击前核对标记。' +
          '\n接收方　' + this.chat.model + ' · ' + this.destination + '\n窗口权限可在系统设置中撤销。本次任务最长 2 分钟。' :
          goal + '\n' + (task.target ? '允许打开　' + task.target : '仅观察当前画面，不执行点击或输入') +
          '\n接收方　' + this.chat.model + ' · ' + this.destination +
          '\n请隐藏敏感内容。按需自动发送整个主屏及局部放大图，最多采集 5 帧，合计最多发送 8 张，最长 2 分钟。图片不写入对话，任务结束即停止。';
        const allowed = await this.pcAsk(task, 0, task.centerApp ? (task.windowSearch ? '允许打开应用并查找？' : '允许打开应用？') : task.autoWindows ? '允许在主屏自动选择窗口？' : task.windowSearch ? '允许自动查找内容？' : '允许本次任务使用主屏？', details,
          task.centerApp ? '授权打开应用' : task.windowSearch ? '授权自动查找' : '授权本次任务', '等待系统共享主屏', Date.now() + 60000);
        if (!allowed || !valid()) return;
      }
      const result = await task.run(valid, (label: string) => {
        if (valid()) this.pcProgress = label;
      }, (preview: ClickPreview): Promise<boolean> => this.pcAsk(task, preview.step ?? 1, preview.title ?? task.action,
        preview.wheel ? '核对红圈是否在可滚动区域内。系统授权后只滚动一次，方向不明时停止。' :
        preview.step ? '请核对红圈和控件文字。涉及授权、提交或敏感操作请停止。系统授权后只点击一次。' :
        '请核对目标应用和红圈位置。仅在正确时继续，系统会请求输入授权。只点击一次，不重试。',
        preview.wheel ? '确认滚动' : '确认点击', '正在核对位置', Date.now() + 20000, preview),
      (image: string): Promise<boolean> => this.pcAsk(task, 0, '这是「' + task.windowTitle + '」吗？',
        '系统未提供标题。请确认上图就是目标窗口，且不含敏感信息。尚未向模型发送画面。' +
        (task.windowImages ? '确认后仅按已授权的范围发图。' : '画面仅用于本机比对。'),
        '确认窗口', '正在核对窗口', Date.now() + 30000, undefined, image), !!task.windowSearch || !!task.centerApp);
      if (!valid()) return;
      if (task.modelDriven) {
        this.computerSession = this.chat.session;
        this.computerRoute = this.route;
        const text = result.text.trim();
        this.computerTurns = turns.slice(-2);
        if (text && text.length <= 1300 && !/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u202a-\u202e\u2066-\u2069]|data:image|base64,/i.test(text)) {
          this.computerTurns.push({ at: Date.now(), value: { goal, result: text } });
        } else this.computerTurns = [];
      }
      this.pcTask = undefined;
      this.discardWindow();
      await this.dispatch(true, undefined, result);
    } catch (error) {
      if (this.pcTask === task) this.chat.notice = task.modelDriven ?
        (task.dispatched ? '任务已停止，部分操作可能已执行。请先核对目标应用，避免重复提交。' :
          (error as Error).message === 'No visible windows' ? '主屏未返回图像，也没有可完整读取的窗口。请将目标窗口与工作台并排。' :
          (error as Error).message === 'Permission' ? '系统未授予本次操作所需的权限，任务已停止。' :
          (error as Error).message === 'Agent format' ? '模型未返回可执行的步骤，请重试或更换模型。' :
            '任务已停止，请检查系统授权、主屏共享和模型连接。') :
        task.centerApp || task.windowTitle || task.autoWindows ?
        this.windowNotice(error as Error, task.dispatched) : task.action ?
        (task.dispatched ? '未能确认点击结果，请查看目标窗口。未自动重试。' :
          this.clickNotice(error as Error)) : task.dispatched ?
        '已停止。打开请求可能已经执行，请在目标窗口核对。' :
        (error as Error).message === 'Observation limit' ? '未能从画面核实结果，已停止。请将相关内容移入主屏后重试。' :
        '已停止观察，请检查系统共享、主屏可见性和模型连接。';
    } finally {
      if (this.pcTask === task) {
        this.pcTask = undefined;
        this.discardWindow();
      }
    }
  }

  async runPcTask(target: PcTaskTarget): Promise<void> {
    if (this.observing || this.windowPreview || !this.computer || !this.canObserve() || !(this.provider instanceof LLM)) return;
    const goal = this.chat.draft.trim();
    if (!goal || goal.startsWith('/') || goal.length > 240) {
      this.chat.notice = '请用 240 字以内的文字描述本次操作。';
      return;
    }
    this.pcCompletion = '';
    const task = new PcTask(this.provider, target);
    this.pcTask = task;
    this.windowSession = this.chat.session;
    this.windowRoute = this.route;
    this.windowPrompt = goal;
    this.observing = true;
    this.pcProgress = '正在检查本窗口已登记的控件';
    this.chat.notice = '';
    const review: PcTaskReview = {
      preview: (step: number, data: Disclosure): Promise<boolean> => {
        const items = data.frame.controls.map((c: Control) => c.id + ' · ' + c.label).join('、');
        return this.pcAsk(task, step, '核对发送内容', data.model + ' · ' + data.endpoint + '\n目标　' + data.goal +
          '\n状态　' + data.frame.state + '\n控件　' + items + '\n本步只发送以上任务、状态与控件，不附带图片和历史。',
          '发送本步', '正在选择下一步', Date.now() + 30000);
      },
      requestInput: (step: number, action: ActionProposal): Promise<boolean> =>
        this.pcAsk(task, step, '申请系统输入授权', action.target + ' · ' + action.label +
          '\n系统授权后仍需单独确认本次动作。', '申请授权', '等待系统授权并复核窗口', action.expiresAt),
      confirm: (step: number, action: ActionProposal): Promise<boolean> =>
        this.pcAsk(task, step, '确认本次操作', action.target + ' · ' + action.label + '\n' + action.goal,
          '执行一次', '正在执行并核对结果', action.expiresAt)
    };
    try {
      const result = await task.run(goal, review);
      if (this.pcTask !== task || !this.matchesWindow()) return;
      const prefix = '已验证 ' + result.verified.toString() + ' 步。';
      if (result.status === 'completed') {
        this.pcCompletion = result.verified === 0 ? '当前状态已满足目标，无需操作。' :
          prefix + '已按窗口状态确认完成。';
        this.chat.draft = '';
      } else {
        this.chat.notice = prefix + (result.status === 'uncertain' ? '最后一步结果未知，请人工核对。' :
          result.status === 'stalled' ? '界面没有继续变化或回到了先前状态，已停止。' :
          result.status === 'limit' ? '已达到步数上限，请接管。' :
          result.status === 'denied' ? '本步未同意，已停止。' :
          result.status === 'expired' ? '任务已超时，请重新核对。' :
          result.status === 'stale' ? '已停止。请检查窗口重叠、控件位置和输入授权。' : '没有可安全执行的下一步，请接管。');
      }
    } catch (err) {
      if (this.pcTask === task) this.chat.notice = '操作已中止，请核对当前窗口。';
    } finally {
      if (this.pcTask === task) {
        this.pcTask = undefined;
        this.discardWindow();
      }
    }
  }

  /** 仅由会话输入区调用。采集与外发是两次独立的操作。 */
  async observeWindow(read: (signal: RequestSignal) => Promise<string | DesktopFrame>, scope: string): Promise<void> {
    if (this.observing || this.windowPreview || !this.computer) return;
    const question = this.chat.draft.trim();
    if (!this.canObserve() || !question || question.startsWith('/') || question.length > 31900) {
      this.chat.notice = '请输入简短的画面问题，或关闭电脑使用。';
      return;
    }
    const request = new RequestSignal();
    this.screenRequest = request;
    this.windowScope = scope;
    this.windowPrompt = question;
    this.windowSession = this.chat.session;
    this.windowRoute = this.route;
    this.observing = true;
    this.chat.notice = '';
    try {
      const result = await read(request);
      const data = typeof result === 'string' ? result : result.data;
      if (this.screenRequest !== request || request.isCancelled()) return;
      if (!this.matchesWindow() || !data.startsWith('data:image/jpeg;base64,/9j/') || data.length > 1398127) {
        throw new Error('Stale window');
      }
      if (scope === '整个主屏' && typeof result !== 'string' && result.layout &&
        question.length <= 240 && !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(question)) {
        this.desktopFrame = result;
        this.guideRatio = result.region.width / result.region.height;
        this.canGuide = true;
      } else if (scope === '整个主屏' && typeof result !== 'string') {
        this.guideHint = result.layout ? '如需指引，请用 240 字以内的单行文字。' :
          '无法确认布局稳定，本次仅支持问答。请待窗口稳定后重试指引。';
      }
      this.windowPreview = data;
      this.armVisualTimeout(request);
    } catch (error) {
      if (this.screenRequest !== request || request.isCancelled()) return;
      this.discardWindow();
      this.chat.notice = scope === '仅本窗口' ?
        '窗口不可用或已发生变化。请保持本窗口在前台后重试，本次未发送。' :
        (error as Error).message === 'Picker unavailable' ?
        '此设备未提供指定窗口选择。本次未取图，也没有发送问题。' :
        '未获取有效画面，已停止。本次未发送，请检查系统授权。';
    } finally {
      if (this.screenRequest === request) this.observing = false;
    }
  }

  private armVisualTimeout(request: RequestSignal): void {
    if (this.windowExpiry !== -1) clearTimeout(this.windowExpiry);
    this.windowUntil = Date.now() + 30000;
    this.windowExpiry = setTimeout(() => {
      if (this.screenRequest === request) {
        this.discardWindow();
        this.chat.notice = '本次画面已过期。请重新观察当前主屏。';
      }
    }, 30000);
  }

  private validPreview(): boolean {
    const now = Date.now();
    return !!this.windowPreview && this.matchesWindow() && now < this.windowUntil && now >= this.windowUntil - 30000;
  }

  async suggestDesktop(): Promise<void> {
    const request = this.screenRequest;
    const frame = this.desktopFrame;
    const client = this.provider;
    if (!request || !frame || this.observing || this.guide || !this.canGuide) return;
    if (!this.validPreview() || frame.data !== this.windowPreview || !(client instanceof LLM)) {
      this.discardWindow();
      return;
    }
    this.observing = true;
    this.armVisualTimeout(request);
    this.guideProgress = '已提交本次画面，正在查找下一步';
    try {
      this.guide = new DesktopGuide(frame, request);
      const label = await this.guide.suggest(client, this.windowPrompt);
      if (this.screenRequest !== request) return;
      if (!this.validPreview()) throw new Error('Stale');
      this.guideLabel = label;
    } catch (err) {
      if (this.screenRequest !== request) return;
      this.discardWindow();
      this.chat.notice = '未能可靠定位。没有执行操作，请检查目标是否清晰可见。';
    } finally {
      if (this.screenRequest === request) {
        this.guideProgress = '';
        this.observing = false;
      }
    }
  }

  async recheckDesktop(read: (signal: Cancellation) => Promise<DesktopFrame>): Promise<void> {
    const request = this.screenRequest;
    const guide = this.guide;
    if (!request || !guide || !this.guideLabel || this.guidePoint || this.observing) return;
    if (!this.validPreview()) { this.discardWindow(); return; }
    this.observing = true;
    this.guideProgress = '正在本机核对目标附近的画面，不再发送';
    try {
      const point = await guide.check(read);
      if (this.screenRequest !== request) return;
      if (!point || !this.validPreview()) {
        this.discardWindow();
        this.chat.notice = '未能确认目标仍在原处。请保持窗口和内容不变，重新观察。';
        return;
      }
      this.guidePoint = point;
    } catch (err) {
      if (this.screenRequest !== request) return;
      this.discardWindow();
      this.chat.notice = '未取得可复核的画面，已结束指引。如需重试，请重新授权读取主屏。';
    } finally {
      if (this.screenRequest === request) {
        this.guideProgress = '';
        this.observing = false;
      }
    }
  }

  discardWindow(): void {
    this.desktopFrame = undefined;
    this.guide = undefined;
    this.canGuide = false;
    this.guideHint = '';
    this.guideLabel = '';
    this.guideProgress = '';
    this.guidePoint = undefined;
    this.guideRatio = 1;
    const task = this.pcTask;
    if (task) {
      this.chat.notice = '电脑操作已停止，请核对最后一步。';
    }
    this.pcTask = undefined;
    this.pcProgress = '';
    this.pcReview = undefined;
    const reply = this.pcReply;
    this.pcReply = undefined;
    if (this.pcTimer !== -1) clearTimeout(this.pcTimer);
    this.pcTimer = -1;
    task?.stop();
    reply?.(false);
    this.screenRequest?.cancel();
    this.screenRequest = undefined;
    if (this.windowExpiry !== -1) clearTimeout(this.windowExpiry);
    this.windowExpiry = -1;
    this.windowUntil = 0;
    this.windowPrompt = '';
    this.windowRoute = '';
    this.windowSession = '';
    this.windowPreview = '';
    this.windowScope = '';
    this.observing = false;
  }

  private stopScreen(): void {
    const grant = this.desktopSharing;
    this.desktopSharing = undefined;
    this.authorizingComputer = false;
    this.shareSession = '';
    this.shareRoute = '';
    grant?.close();
    this.computerTurns = [];
    this.pcCompletion = '';
    this.discardWindow();
    this.computer = false;
  }

  async confirmWindow(): Promise<void> {
    if (this.guide || this.observing) return;
    const frame = this.windowPreview;
    const valid = this.validPreview();
    this.discardWindow();
    if (!valid) return;
    await this.dispatch(true, frame);
  }

  attachImage(session: string, name: string, data: string): void {
    if (this.chat.session !== session || this.selected || !this.visionAvailable || this.chat.running || !this.ready ||
      !this.active || !this.destination) throw new Error('Image unavailable');
    this.stopScreen();
    this.imageName = name;
    this.imageData = data;
    this.sharing = '';
  }

  clearImage(): void {
    this.stopScreen();
    this.imageData = '';
    this.imageName = '';
    this.sharing = '';
  }

  @Trace names: string[] = [];
  @Trace filesEnabled: boolean = false;
  @Trace delegateEnabled: boolean = false;
  @Trace tokens: number = 0;
  @Trace memory: string = '';
  @Trace lastAnswer: string = '';
  private documents?: DocumentStore;
  private provider?: Provider;

  @Trace permission: PermissionPreset = 'ask';

  setPermission(preset: PermissionPreset, session: string): boolean {
    if (!this.runtime || !this.active || !this.ready || !this.foreground || this.chat.running ||
      this.remoteReview || this.sharing || this.unresolved || this.turnBudget || this.chat.session !== session ||
      (preset === 'sessionRead' && (!this.filesEnabled || !this.toolsSupported))) return false;
    try {
      const reads: string[] = ['list_files', 'read_file', 'search_files'];
      this.runtime.setPermissions(this.id(), preset, preset === 'sessionRead' ? reads : []);
      this.revokeCode();
      this.permission = preset;
      this.reviewedPrompt = '';
      return true;
    } catch (err) { return false; }
  }

  revokeReads(): void {
    if (this.permission !== 'sessionRead') return;
    this.runtime?.revokePermissions(this.id());
    this.permission = 'ask';
    this.retained = undefined;
    this.reviewedPrompt = '';
  }

  async enableFiles(value: boolean): Promise<void> {
    if (!this.ready || !this.host || !this.documents || this.chat.running || !this.toolsSupported ||
      !this.active || !this.foreground || value === this.filesEnabled) return;
    this.ready = false;
    try {
      if (value) await this.host.mount([new FilePlugin(this.documents, () => this.reloadNames(), () => sessionKey(this.id()),
        (ctx, input, label, result) => this.toolResult(ctx, input, label, result))]);
      else { this.revokeReads(); await this.host.unmount('session-files'); }
      if (!value) this.revokeNext();
      this.policy.files = value;
      this.filesEnabled = value;
    } finally { this.ready = true; }
  }

  async enableDelegate(value: boolean): Promise<void> {
    if (!this.ready || !this.host || !this.provider || (!this.destination && !(this.provider instanceof LocalDemo)) || this.chat.running || !this.toolsSupported ||
      !this.active || !this.foreground || value === this.delegateEnabled) return;
    this.ready = false;
    try {
      if (value) await this.host.mount([new DelegateTool(this.provider, this.destination || '本地演示', this.route,
        (group: JobGroup, create: boolean) => this.recordJobs(group, create))]);
      else await this.host.unmount('work-delegate');
      if (!value) this.revokeNext();
      this.policy.delegate = value ? (this.destination || '本地演示') : '';
      if (!value) this.discardPlan();
      this.delegateEnabled = value;
    } finally { this.ready = true; }
  }

  private reloadNames(): void { this.names = this.documents?.names(sessionKey(this.id())) ?? []; }

  diagnoseCopies(): string {
    if (!this.documents || !this.ready || !this.active || !this.foreground || this.chat.running) throw new Error('Unavailable');
    return inspectCopies(this.documents, sessionKey(this.id()));
  }

  // 在发送前保留请求编号，断线或进程重启后只能靠原编号核对，不自动重发。
  rememberStation(session: string, url: string, tool: string, input: string): void {
    const book = this.notebook;
    const args = JSON.parse(input) as Record<string, string>;
    if (!book || !this.active || !this.ready || !this.foreground || session !== this.chat.session ||
      !['hcompass_test', 'hcompass_build', 'hcompass_run'].includes(tool) || !validWorkstationArgs(tool, args, true)) {
      throw new Error('Invalid task');
    }
    if (!this.sessions.some((item: SessionSummary) => item.id === session)) {
      this.title = '工作站任务';
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    const key = sessionKey(this.id());
    book.db.executeSync('INSERT OR REPLACE INTO hh_station_requests(scope,endpoint,request,tool) VALUES(?,?,?,?)',
      [key, url, args['requestId'], tool === 'hcompass_run' ? tool + '/' + args['command'] + '/' + args['variant'] : tool]);
    book.db.executeSync('DELETE FROM hh_station_requests WHERE rowid IN (SELECT rowid FROM hh_station_requests ' +
      'WHERE scope=? AND endpoint=? ORDER BY rowid DESC LIMIT -1 OFFSET 10)', [key, url]);
  }

  // 专用端点键隔离终端凭证和普通任务历史，按当前会话回收。凭证不进入对话或工具轨迹。
  terminalOwner(session: string, scope: string, create: boolean): string {
    const book = this.notebook;
    if (!book || !this.active || !this.ready || !this.foreground || session !== this.chat.session) {
      throw new Error('Unavailable');
    }
    const endpoint = scope + '#terminal';
    if (!create) return this.recentStation(endpoint)[0]?.requestId ?? '';
    const owner = util.generateRandomUUID();
    if (!this.sessions.some((item: SessionSummary) => item.id === session)) {
      this.title = '工作站终端';
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
    }
    const key = sessionKey(this.id());
    book.db.executeSync('INSERT OR REPLACE INTO hh_station_requests(scope,endpoint,request,tool) VALUES(?,?,?,?)',
      [key, endpoint, owner, 'terminal']);
    book.db.executeSync('DELETE FROM hh_station_requests WHERE scope=? AND endpoint=? AND request<>?', [key, endpoint, owner]);
    return owner;
  }

  recentStation(url: string): StationRequest[] {
    const list: StationRequest[] = [];
    if (!this.notebook || !this.ready) return list;
    const rows = this.notebook.db.querySqlSync('SELECT request,tool FROM hh_station_requests ' +
      'WHERE scope=? AND endpoint=? ORDER BY rowid DESC LIMIT 10', [sessionKey(this.id()), url]);
    try {
      while (rows.goToNextRow()) {
        const fields = rows.getString(1).split('/');
        const row: StationRequest = { requestId: rows.getString(0), tool: fields[0] };
        if (fields[0] === 'hcompass_run' && fields.length === 3) {
          row.command = fields[1];
          row.variant = fields[2];
        }
        list.push(row);
      }
    } finally { rows.close(); }
    return list;
  }

  readDocument(name: string): string {
    return this.documents?.read(sessionKey(this.id()), name) ?? '';
  }

  previousDocument(name: string): string {
    return this.documents?.previous(sessionKey(this.id()), name) ?? '';
  }

  undoDocument(name: string, previous: string): void {
    if (!this.ready || !this.active || !this.foreground || !this.documents || this.chat.running) throw new Error('Unavailable');
    this.documents.undo(sessionKey(this.id()), name, previous);
  }

  private copies(session: string): DocumentStore {
    if (!this.documents || !this.active || !this.ready || this.chat.running || session !== this.chat.session ||
      !this.foreground) throw new Error('Inactive session');
    return this.documents;
  }

  artifact(session: string, name: string): ArtifactVersion {
    return this.copies(session).version(sessionKey(this.id()), name, this.runtime?.readAfter(this.id()) ?? []);
  }

  checkArtifact(session: string, version: ArtifactVersion): void {
    if (JSON.stringify(this.artifact(session, version.name)) !== JSON.stringify(version)) throw new Error('Copy changed');
  }

  deliveryHistory(session: string, name: string): DeliveryReceipt[] {
    return this.copies(session).receipts(sessionKey(this.id()), name);
  }

  recordDelivery(session: string, version: ArtifactVersion, action: string, target: string, approved: number): void {
    this.checkArtifact(session, version);
    if (!target || !['写回', '另存', '分享面板'].includes(action) || (action === '写回' && !version.original)) {
      throw new Error('Invalid receipt');
    }
    this.copies(session).delivered(sessionKey(this.id()), { version, action, target, approved, recorded: Date.now() });
  }

  reviseCopy(session: string, version: ArtifactVersion, text: string): void {
    this.checkArtifact(session, version);
    this.copies(session).revise(sessionKey(this.id()), 'manual:' + util.generateRandomUUID(), version.name,
      this.readDocument(version.name), text);
  }

  revokeSource(session: string, version: ArtifactVersion): void {
    this.checkArtifact(session, version);
    this.copies(session).revoke(sessionKey(this.id()), version.name);
  }

  importCopy(session: string, doc: DocumentText, link?: SourceLink, answer: string = ''): string {
    const store = this.copies(session);
    const key = sessionKey(this.id());
    const names = store.names(key);
    const ext = doc.name.match(/(?:\.(?:docx|pdf))?\.[^.]+$/i)?.[0] ?? '';
    const stem = doc.name.slice(0, doc.name.length - ext.length);
    let name = doc.name;
    for (let n = 2; names.includes(name); n++) {
      if (store.read(key, name) === doc.text && !answer) {
        const current = this.artifact(session, name);
        if ((link?.original ?? '') === current.original && (!link || current.baseline === link.baseline)) return name;
      }
      name = stem.slice(0, 58).replace(/[. ]+$/, '') + '-' + n + ext;
    }
    const copy: DocumentText = { name, text: doc.text };
    if (answer) store.create(key, 'answer:' + answer, name, doc.text);
    else this.importProject(session, [copy], undefined, link ? [link] : undefined);
    this.reloadNames();
    return name;
  }

  saveAnswer(session: string): string {
    const store = this.copies(session);
    const reply = this.runtime?.readAfter(this.id()).reverse().find((e: Fact) => e.kind === 'assistant.completed');
    if (!reply?.text || reply.text !== this.lastAnswer) throw new Error('No reply');
    const prior = store.written(sessionKey(this.id()), 'answer:' + reply.turn);
    if (prior && store.read(sessionKey(this.id()), prior) === reply.text) return prior;
    if (prior) throw new Error('Edited reply');
    return this.importCopy(session, { name: '回答-' + reply.seq + '.md', text: reply.text }, undefined, reply.turn);
  }

  changeDocument(session: string, name: string, text?: string): void {
    if (!this.ready || !this.active || !this.notebook || !this.documents || this.chat.running ||
      session !== this.chat.session) throw new Error('Unavailable');
    const key = sessionKey(this.id());
    if (text === undefined) this.documents.remove(key, name);
    else {
      this.documents.create(key, JSON.stringify([key, 'import', util.generateRandomUUID()]), name, text);
      if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
        this.title = name;
        this.notebook.touch(this.id(), this.owner, this.title);
        this.sessions = this.notebook.list(this.owner);
      }
    }
    this.reloadNames();
  }

  stationDelivery(session: string, origin: string): StationDelivery | undefined {
    if (!this.active || !this.foreground || !this.ready || this.chat.session !== session) return undefined;
    return this.documents?.delivery(sessionKey(this.id()), origin);
  }

  importProject(session: string, docs: DocumentText[], base?: DeliveryBase, links?: SourceLink[]): void {
    if (!this.active || !this.ready || !this.foreground || this.chat.running || this.chat.session !== session ||
      !this.documents || !this.notebook) throw new Error('Unavailable');
    const key = sessionKey(this.id());
    this.documents.importSet(key, JSON.stringify([key, 'project', util.generateRandomUUID()]), docs, base, links);
    if (!this.sessions.some((s: SessionSummary) => s.id === session)) {
      this.title = docs.length === 1 ? docs[0].name : '开发者工作区';
      this.notebook.touch(this.id(), this.owner, this.title);
      this.sessions = this.notebook.list(this.owner);
    }
    this.reloadNames();
  }

  lastPatch(): PatchRecord | undefined {
    return this.documents?.latestPatch(sessionKey(this.id()));
  }

  previewChanges(raw: string): ChangeSet {
    const store = this.documents;
    if (!store || !this.active || !this.ready || !this.foreground || this.chat.running) throw new Error('Unavailable');
    return parseChangeSet(raw);
  }

  changeStatus(change: ChangeSet): string {
    const docs = change.files.filter((file: ChangeEntry) => this.names.includes(file.name))
      .map((file: ChangeEntry): DocumentText => ({ name: file.name, text: this.readDocument(file.name) }));
    return compareChangeSet(change, docs);
  }

  applyChanges(session: string, raw: string): void {
    if (!this.documents || !this.active || !this.ready || !this.foreground || this.chat.running ||
      this.unresolved || session !== this.chat.session) throw new Error('Unavailable');
    this.documents.applyChangeSet(sessionKey(this.id()), 'import-' + util.generateRandomUUID(), raw);
    this.reloadNames();
  }

  exportPatch(operation: string): ChangeSet {
    if (!this.active || !this.ready || !this.foreground || this.chat.running || !this.documents) throw new Error('Unavailable');
    return this.documents.exportPatch(sessionKey(this.id()), operation);
  }

  undoPatch(operation: string): void {
    if (!this.active || !this.ready || !this.foreground || this.chat.running || !this.documents) throw new Error('Unavailable');
    this.revokeNext();
    this.documents.undoPatch(sessionKey(this.id()), operation);
    this.reloadNames();
  }

  saveMemory(text: string): void {
    if (!this.ready || !this.active || !this.documents || this.chat.running) throw new Error('Unavailable');
    this.documents.remember(this.owner, text.trim());
    this.memory = text.trim();
  }

  private fileEvent(e: Fact, tool: string): ChatLine | undefined {
    const id = e.turn + '/' + e.seq;
    if (e.kind === 'tool.requested') this.progress = '等待确认 · ' + tool;
    if (e.kind === 'tool.started') {
      this.progress = '执行中 · ' + tool;
      if (tool === 'apply_patch' || tool === 'edit_file' || tool === 'create_file' || ['delegate_task', 'delegate_tasks', 'ask_user'].includes(tool)) this.previous = '';
    }
    if (e.kind === 'approval.resolved' && e.text === 'session') {
      return { id, kind: 'tool', text: '已使用会话读取授权 · ' + tool };
    }
    if (e.kind === 'approval.resolved' && e.text === 'denied') return { id, kind: 'tool', text: '已拒绝 · ' + tool };
    if (e.kind === 'tool.finished' || e.kind === 'tool.reconciled') {
      this.progress = '正在整理结果';
      const ok = e.text === 'ok' || e.text === 'applied';
      if (tool === 'delegate_task' || tool === 'delegate_tasks') {
        const group = this.groups.find((value: JobGroup) => value.operation === e.operation);
        if (group) return { id, kind: 'tool', text: '已委派 ' + group.steps.length + ' 项，结果见任务进度' };
      }
      if (tool === 'apply_patch') {
        const applied = !!this.documents?.written(sessionKey(this.id()), e.operation);
        return { id, kind: 'tool', text: applied ? '已应用多文件修改 · 可在工作区撤销' :
          '未保留此组修改，请核对当前文件' };
      }
      const name = (tool === 'create_file' || tool === 'edit_file') && ok ? this.documents?.written(sessionKey(this.id()), e.operation) : '';
      return { id, kind: 'tool', text: name ? (tool === 'edit_file' ? '已修改 · ' : '已新建 · ') + name :
        (tool === 'edit_file' ? '未修改文件，请核对原文' : (ok ? '已完成 · ' : '未完成 · ') + tool) };
    }
    return undefined;
  }

  readonly chat: ChatState = new ChatState();
  @Trace sessions: SessionSummary[] = [];
  @Trace title: string = '新会话';
  @Trace toolEnabled: boolean = true;
  @Trace ready: boolean = false;
  @Trace retry: boolean = false;
  @Trace mountedNative: string[] = [];
  private pluginVersion: number = -1;
  @Trace plugins: PluginRow[] = [];
  @Trace selected: string = '';
  @Trace pluginNotice: string = '';
  @Trace revision: number = 0;
  private profile?: PluginProfile;
  private refreshTask?: RequestSignal;
  private source?: RegistrySource;
  private snapshot: string = '';
  @Trace savedModel: string = '';
  @Trace needsModel: boolean = false;
  @Trace modelReadFailed: boolean = false;
  readonly enableDemo: boolean;
  @Trace vaultNotice: string = '';
  @Trace toolsSupported: boolean = true;
  @Trace sharing: string = '';
  @Trace destination: string = '';
  private vault: ModelVault;
  private route: string = '';
  @Trace spaces: SpaceEntry[] = [];
  @Trace spaceId: string = '';
  @Trace activeRules: ProjectRule[] = [];
  @Trace anchor: string = '';
  private directory?: SpaceDirectory;
  private spaceOwner: string;
  private messages?: DialogueIndex;
  private approvedRules: string = '';
  private ruleDirectory: string = '';
  private ruleLimit: number = 0;

  space(): SpaceEntry | undefined {
    return this.spaces.find((entry: SpaceEntry) => entry.id === this.spaceId);
  }

  canMove(): boolean {
    return this.canSwitchModel() && !this.drafts.size && !this.runningTask && !this.agentBusy;
  }

  registerSpace(name: string, root: string, station: string, editing: boolean): SpaceEntry {
    if (!this.directory || !this.canMove() || (editing && !this.spaceId)) throw new Error('Not ready');
    const entry = this.directory.save(editing ? this.spaceId : '', name, root, station);
    this.spaces = this.directory.list();
    return entry;
  }

  importSpace(json: string, rename?: string): SpaceEntry {
    const manifest = readProjectManifest(json);
    return this.registerSpace(rename ?? manifest.name, manifest.root, '', false);
  }

  spaceManifest(): string {
    const entry = this.directory?.current(this.spaceId);
    if (!entry) throw new Error('Invalid project');
    const value: ProjectManifest = { schema: 1, name: entry.name, root: entry.root };
    return JSON.stringify(value, null, 2);
  }

  mappedStations(projects: StationProject[]): StationProject[] {
    if (!this.spaceId) return projects;
    try {
      const entry = this.directory?.current(this.spaceId);
      return projects.filter((p: StationProject) => entry?.station === stationBinding(p));
    } catch (err) { return []; }
  }

  previewRules(directory: string, limit: number): ProjectRule[] {
    const project = this.directory?.current(this.spaceId);
    const docs = this.documents;
    if (!project || !docs || !this.active || !this.ready || !this.foreground || this.selected ||
      this.imageData || this.chat.running && !this.approvedRules) throw new Error('Invalid scope');
    const key = sessionKey(this.id());
    const names = docs.names(key);
    return projectRules(project.root, directory, limit, (name: string): string | undefined =>
      names.includes(name) ? docs.read(key, name) : undefined);
  }

  applyRules(session: string, directory: string, limit: number, preview: ProjectRule[]): void {
    if (session !== this.chat.session || this.sharing || this.chat.running || this.unresolved ||
      !preview.some((rule: ProjectRule) => rule.included) ||
      JSON.stringify(this.previewRules(directory, limit)) !== JSON.stringify(preview)) throw new Error('Rules changed');
    this.ruleDirectory = directory;
    this.ruleLimit = limit;
    this.approvedRules = JSON.stringify(preview);
    this.activeRules = preview.filter((rule: ProjectRule) => rule.included);
    this.turnBudget = undefined;
  }

  clearRules(): void {
    this.activeRules = [];
    this.approvedRules = '';
    this.sharing = '';
    this.turnBudget = undefined;
  }

  private verifyRules(): boolean {
    if (!this.approvedRules && !this.activeRules.length) return true;
    try {
      const next = this.previewRules(this.ruleDirectory, this.ruleLimit);
      if (JSON.stringify(next) === this.approvedRules &&
        JSON.stringify(next.filter((rule: ProjectRule) => rule.included)) === JSON.stringify(this.activeRules)) return true;
    } catch (err) {}
    this.clearRules();
    this.chat.notice = '项目路径、指令或当前模式已变化。请重新预览，尚未发送。';
    return false;
  }

  searchMessages(query: string, session: string = '', offset: number = 0): SessionMatch[] {
    if (!this.active || !this.ready || !this.foreground || !this.messages) return [];
    return this.messages.search(query, session, offset);
  }

  family(session: string): SessionEdge[] {
    if (!this.active || !this.ready || !this.foreground || !this.messages) return [];
    return this.messages.relations(sessionKey({ account: this.account, workspace: this.group, session }));
  }

  private selectedEvents(session: string): Fact[] {
    if (!this.runtime || !this.notebook || !this.ready || !this.active || !this.foreground || this.chat.running ||
      !this.notebook.list(this.owner).some((row: SessionSummary) => row.id === session)) throw new Error('Missing session');
    return this.runtime.readAfter({ account: this.account, workspace: this.group, session });
  }

  exportMessages(session: string, selection: number[]): string {
    const rows = this.selectedEvents(session);
    const title = this.notebook?.list(this.owner).find((item: SessionSummary) => item.id === session)?.title;
    if (!title) throw new Error('Missing title');
    return exportDialogue(title, rows, selection);
  }

  locateMessage(session: string, seq: number): void {
    const event = this.selectedEvents(session).find((e: Fact) => e.seq === seq);
    if (!event || !visibleMessage(session, '', event) || this.unresolved || !this.notebook) throw new Error('Not available');
    this.sessions = this.notebook.list(this.owner);
    if (session !== this.chat.session) this.select(session);
    this.anchor = event.turn + '/' + seq;
  }

  branchMessage(session: string, seq: number): void {
    if (!this.messages || !this.notebook || !this.canMove()) throw new Error('Busy');
    const key = util.generateRandomUUID();
    const parent = sessionKey({ account: this.account, workspace: this.group, session });
    const child = sessionKey({ account: this.account, workspace: this.group, session: key });
    const source = this.sessions.find((item: SessionSummary) => item.id === session);
    if (!source) throw new Error('Missing session');
    this.messages.link(parent, seq, child, key, '分支 · ' + source.title.slice(0, 24));
    this.sessions = this.notebook.list(this.owner);
    this.select(key);
    this.chat.notice = '已关联原消息。新会话未复制历史、文件或授权。';
  }

  private owner: string;
  private account: string;
  private group: string;
  private host?: Cordis;
  private runtime?: Harness;
  private notebook?: Notebook;
  private active: boolean = true;
  @Trace planning: boolean = false;
  @Trace remoteUrl: string = '';
  @Trace remoteReview: Ticket | undefined = undefined;
  @Trace unresolved: string = '';
  @Trace progress: string = '';
  @Trace waitingRetry: boolean = false;
  private operations: Map<string, string> = new Map();
  private policy: WorkPolicy;
  private discovery?: RequestSignal;
  @Trace codeIssues: number = 0;
  @Trace lastStationFailure: string = '';
  @Trace codeAccess: string = '';
  codeScope: string = '';
  codeRevision: string = '';
  private codeTool?: AgentLanguage;
  private codeEpoch: number = 0;
  private codeCleanup?: Promise<void>;

  async allowCode(project: StationProject, catalog: StationManifest, excerpt: boolean, transport?: RemoteTransport): Promise<boolean> {
    const host = this.host;
    if (!host || !this.active || !this.foreground || !this.ready || this.chat.running || this.unresolved ||
      this.remoteReview || this.sharing || this.selected || !this.toolsSupported || this.permission === 'readOnly' ||
      this.codeTool || catalog.id !== project.id) return false;
    const scope = sessionKey(this.id());
    const route = this.route;
    const epoch = ++this.codeEpoch;
    const valid = (): boolean => this.active && this.foreground && this.host === host && this.codeEpoch === epoch &&
      this.permission !== 'readOnly' && this.route === route && sessionKey(this.id()) === scope;
    this.ready = false;
    try {
      await this.codeCleanup;
      if (!valid()) return false;
      const tool = new AgentLanguage(project, catalog, scope, excerpt, valid, () => {
        this.revokeCode(false);
        this.chat.notice = '工作站版本或连接已变化，代码授权已撤销。请刷新后重新授权。';
      }, (count: number) => { if (valid()) this.codeIssues = count; }, transport);
      await host.mount([tool]);
      if (!valid()) {
        tool.close();
        await host.unmount(tool.id);
        return false;
      }
      this.codeTool = tool;
      this.policy.codeAllowed = (ticket: Ticket): boolean => tool.allows(ticket);
      this.codeScope = project.url + '#' + project.id;
      this.codeRevision = catalog.revision;
      this.codeAccess = project.title + (excerpt ? ' · 含诊断行' : ' · 只读分析');
      this.reviewedPrompt = '';
      return true;
    } catch (err) { return false; }
    finally { if (this.active && this.host === host) this.ready = true; }
  }

  revokeCode(stop: boolean = true): void {
    this.codeEpoch++;
    const tool = this.codeTool;
    if (!tool) return;
    this.codeTool = undefined;
    this.policy.codeAllowed = undefined;
    this.codeIssues = 0;
    this.codeAccess = '';
    this.codeScope = '';
    this.codeRevision = '';
    this.reviewedPrompt = '';
    if (stop && this.chat.running) this.cancel();
    tool.close();
    this.codeCleanup = this.host?.unmount(tool.id).then(() => {}).catch(() => {});
  }

  lineTarget(session: string): string {
    if (!this.provider || (!this.destination && !(this.provider instanceof LocalDemo)) || !this.ready ||
      !this.active || !this.foreground || session !== this.chat.session || this.unresolved || this.remoteReview ||
      this.sharing || this.permission === 'readOnly' || this.selected) return '';
    return JSON.stringify([this.route, this.chat.model, this.destination, String(this.codeEpoch)]);
  }

  async proposeStationLine(session: string, approval: LineApproval, signal: RequestSignal): Promise<LineFix> {
    return this.stationRequest<LineFix>(session, approval.target, signal,
      (model: Provider): Promise<LineFix> => proposeLine(approval.input, model, signal));
  }

  async proposeStationGroup(session: string, target: string, inputs: LineInput[], signal: RequestSignal): Promise<LineFix[]> {
    return this.stationRequest<LineFix[]>(session, target, signal,
      (model: Provider): Promise<LineFix[]> => proposeLines(inputs, model, signal));
  }

  private async stationRequest<T>(session: string, target: string, signal: RequestSignal,
    execute: (model: Provider) => Promise<T>): Promise<T> {
    const provider = this.provider;
    if (!provider || this.chat.running || !target || this.lineTarget(session) !== target ||
      signal.isCancelled()) throw new Error('Unavailable');
    this.chat.running = true;
    this.repairSignal = signal;
    const timeout = setTimeout(() => signal.cancel(), 90000);
    try {
      const stop = new Promise<never>((resolve, reject) => {
        signal.onCancel(() => reject(new Error('Cancelled')));
      });
      const fix = await Promise.race([execute(provider), stop]);
      if (signal.isCancelled() || provider !== this.provider || this.lineTarget(session) !== target) {
        throw new Error('Expired');
      }
      return fix;
    } finally {
      clearTimeout(timeout);
      this.chat.running = false;
      this.repairSignal = undefined;
    }
  }

  private remoteClient?: McpClient;
  private gate: ApprovalGate;
  private previous: string = '';
  private unsubscribe?: () => void;
  private drafts: Map<string, string> = new Map();
  private pending: string = '';
  private flush: number = -1;
  private foreground: boolean = true;
  private counter: number = 0;

  constructor(account: string = 'local', group: string = 'personal', source?: RegistrySource, enableDemo: boolean = false, projectId: string = '') {
    this.enableDemo = enableDemo;
    this.source = source;
    this.account = account;
    this.spaceOwner = JSON.stringify([account, group]);
    this.spaceId = projectId;
    this.group = projectId ? 'hcompass:' + textDigest(JSON.stringify([group, projectId])) : group;
    this.owner = JSON.stringify([account, this.group]);
    this.vault = new ModelVault(this.owner);
    this.gate = new ApprovalGate((token: string, items: string[], source: string) => {
      this.chat.proposed = items;
      this.chat.origin = source;
      this.chat.awaiting = token;
    }, () => this.active && this.foreground && this.toolEnabled);
    this.policy = new WorkPolicy(this.gate, () => this.active && this.foreground,
      () => this.planning, () => this.remoteUrl, (request: Ticket | undefined) => { this.remoteReview = request; });
    this.policy.agentAllowed = (ticket: Ticket) => this.agent?.key === sessionKey(ticket.session) &&
      this.agent?.allows(ticket.tool, true) === true && !!this.agentTarget(ticket);
  }

  async open(context: common.UIAbilityContext): Promise<void> {
    try {
      const db = await relationalStore.getRdbStore(context, { name: 'harness_workbench.db',
        securityLevel: relationalStore.SecurityLevel.S3 });
      if (!this.active) return;
      this.directory = new SpaceDirectory(new RdbVersionStorage(db, this.spaceOwner));
      this.spaces = this.directory.list();
      if (this.spaceId) this.directory.get(this.spaceId);
      this.notebook = new Notebook(db);
      this.messages = new DialogueIndex(db, this.owner);
      this.jobStore = new JobStore(db);
      this.schedule = new ScheduleStore(db, this.owner);
      this.refreshQueue();
      this.documents = new DocumentStore(db);
      this.cards = new MemoryBook(db, this.owner);
      this.historyBudget = this.cards.budget();
      this.library = new ReferenceLibrary(db, this.documents, this.owner, this.cards);
      this.memory = this.documents.memory(this.owner);
      try { this.openProfile(db); } catch (error) { this.pluginNotice = '无法验证本地目录，扩展已停用。'; }
      try {
        for (let i = 0; i < 3; i++) {
          try { this.rememberRole(i, await this.roleVault(i).route()); }
          catch (err) { this.vaultNotice = '部分会审角色配置无法读取，请重新配置。'; }
        }
        const saved = await this.vault.route();
        if (saved && this.active) {
          const client = this.vault.client(saved);
          await this.connect(client, saved.model, saved.tools && (saved.meeting ?? true), saved);
          this.savedModel = saved.model;
          return;
        }
      } catch (error) {
        this.modelReadFailed = true;
        this.vaultNotice = '无法读取本机模型配置。请解锁设备后重试，或重新配置模型。';
      }
      if (!this.active) return;
      if (this.enableDemo) await this.connect(new LocalDemo(), '本地演示', true);
      else this.needsModel = true;
    } catch (err) { this.chat.notice = '无法打开本地工作区，请重新进入。'; }
  }

  async restoreModel(): Promise<boolean> {
    if (!this.needsModel || !this.active || !this.foreground) return false;
    try {
      const saved = await this.vault.route();
      if (!saved || !this.needsModel || !this.active || !this.foreground) return false;
      await this.connect(this.vault.client(saved), saved.model, saved.tools && (saved.meeting ?? true), saved);
      this.savedModel = saved.model;
      this.modelReadFailed = false;
      this.vaultNotice = '';
      return this.ready;
    } catch (err) { return false; }
  }

  async useModel(route: ModelRoute, token: string, remember: boolean): Promise<void> {
    if ((!this.ready && !this.needsModel) || !this.active || !this.foreground || this.chat.running) throw new Error('Busy');
    let client: LLM;
    if (remember) {
      const record: ModelRoute = { provider: route.provider, protocol: route.protocol, baseURL: route.baseURL,
        model: route.model, tools: route.tools, meeting: this.toolEnabled };
      await this.vault.save(record, token);
      this.savedModel = route.model;
      client = this.vault.client(route);
    } else {
      client = LLM.create({ provider: route.provider, protocol: route.protocol, baseURL: route.baseURL, model: route.model,
        capabilities: { toolCalling: route.tools }, credential: async (): Promise<string> => token });
    }
    if (!this.active || !this.foreground) throw new Error('Closed');
    await this.connect(client, route.model, route.tools && this.toolEnabled, route, true);
    if (remember) this.modelReadFailed = false;
    if (!this.modelReadFailed) this.vaultNotice = '';
  }

  async forgetModel(): Promise<void> {
    if ((!this.ready && !this.needsModel) || this.chat.running || !this.active) throw new Error('Busy');
    await this.vault.forget();
    this.savedModel = '';
    this.vaultNotice = '';
    this.modelReadFailed = false;
    if (!this.active) return;
    if (this.enableDemo) {
      await this.connect(new LocalDemo(), '本地演示', this.toolEnabled);
      return;
    }
    // Retire the active provider and grants. History stays in the workspace database.
    this.scheduleSignal?.cancel();
    this.discovery?.cancel();
    this.refreshTask?.cancel();
    this.remoteClient?.disconnect();
    this.remoteClient = undefined;
    this.remoteUrl = '';
    this.select('');
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.leaveAgent();
    const host = this.host;
    this.host = undefined;
    this.agents = undefined;
    this.runtime = undefined;
    this.stopScreen();
    this.screenAvailable = false;
    this.visionAvailable = false;
    this.provider = undefined;
    this.mountedNative = [];
    this.ready = false;
    this.destination = '';
    this.route = '';
    this.chat.model = '未配置模型';
    this.toolEnabled = true;
    this.needsModel = true;
    await host?.close();
  }

  private openProfile(db: relationalStore.RdbStore): void {
    const version = this.savedPluginVersion(db);
    let snapshot = '';
    const rows = db.querySqlSync('SELECT grants,snapshot FROM hh_plugins WHERE owner=?', [this.owner]);
    let grants = '';
    let index = LOCAL_CATALOG;
    try {
      if (rows.goToNextRow()) {
        grants = rows.getString(0);
        snapshot = rows.getString(1);
        if (snapshot) {
          if (!this.source) throw new Error('Missing registry key');
          const remote = verifyIndex(snapshot, this.source.publicKey);
          const local = parseCatalog(index);
          const cached = parseCatalog(remote);
          if (cached.revision >= local.revision) {
            if (local.revoked.some((id: string) => !cached.revoked.includes(id))) throw new Error('Revoked');
            index = remote;
          } else if (cached.revoked.some((id: string) => !local.revoked.includes(id))) throw new Error('Revoked');
        }
      }
    } finally { rows.close(); }
    const next = new PluginProfile(index, grants, (state: string) => this.persist(state, this.snapshot),
      () => this.pluginsCurrent());
    if (version !== this.savedPluginVersion(db)) throw new Error('Stale profile');
    this.snapshot = snapshot;
    this.pluginVersion = version;
    this.profile = next;
  }

  private savedPluginVersion(db: relationalStore.RdbStore): number {
    const rows = db.querySqlSync('SELECT cast(revision as text) FROM hh_plugin_versions WHERE owner=?', [this.owner]);
    try { return rows.goToNextRow() ? Number(rows.getString(0)) : 0; } finally { rows.close(); }
  }

  private pluginsCurrent(): boolean {
    try {
      return this.active && !!this.notebook && this.pluginVersion === this.savedPluginVersion(this.notebook.db);
    } catch (e) { return false; }
  }

  private persist(state: string, snapshot: string): void {
    if (!this.notebook || !this.active) throw new Error('Closed');
    const db = this.notebook.db;
    db.beginTransaction();
    try {
      if (this.savedPluginVersion(db) !== this.pluginVersion) throw new Error('Stale profile');
      db.executeSync('INSERT OR REPLACE INTO hh_plugins VALUES(?,?,?)', [this.owner, state, snapshot]);
      db.executeSync('INSERT OR REPLACE INTO hh_plugin_versions VALUES(?,?)', [this.owner, this.pluginVersion + 1]);
      db.commit();
      this.pluginVersion++;
    } catch (e) { db.rollBack(); throw new Error('Plugin write failed'); }
  }

  pluginState(row: PluginRow): ExtensionCheck {
    return checkPlugin(row, !!this.provider && !this.needsModel, this.provider instanceof LocalDemo, this.toolsSupported,
      { readOnly: this.permission === 'readOnly', presetAllowed: this.agent?.allows('save_todos', false) !== false });
  }

  serviceState(url: string): ExtensionCheck {
    const link = this.agentServices.find((s: ServiceInfo) => s.url === url);
    const selected = this.agentState?.selected ?? 0;
    const preset = this.agentState?.presets[selected - 1];
    return checkService(link, this.agentGroups.includes('connector') &&
      this.agent?.allows('connector_call', true) === true, this.toolsSupported,
      { readOnly: this.permission === 'readOnly', presetAllowed: !preset || preset.groups.includes('connector') });
  }

  stationState(project: StationProject): ExtensionCheck {
    const key = project.url + '#' + project.id;
    return checkStation(this.lastStationFailure === key, !!this.codeAccess && this.codeScope === key);
  }

  private forgetPins(): void {
    if (!this.agentSkills.length) return;
    this.agentSkills = [];
    this.agent?.grant(this.agentGroups, []);
  }

  recheckPlugins(): void {
    if (!this.active || !this.foreground || !this.ready || !this.notebook || this.chat.running) return;
    if (!this.profile || !this.pluginsCurrent()) {
      this.selected = '';
      this.forgetPins();
      try {
        this.openProfile(this.notebook.db);
        this.pluginNotice = '已重新读取工作区，请核对扩展并重新选择。';
      } catch (e) {
        this.pluginNotice = '无法验证本地目录，请稍后重新检查。';
      }
    }
    this.listPlugins();
  }

  private allowed(): string[] { return this.toolEnabled ? ['save_todos'] : []; }

  private listPlugins(): void {
    this.plugins = this.profile?.rows(this.allowed()) ?? [];
    this.revision = this.profile?.revision() ?? 0;
    if (!this.plugins.some((p: PluginRow) => p.bundle.id === this.selected && p.enabled && !p.blocked)) {
      this.selected = '';
    }
  }

  changePlugin(id: string, action: string): boolean {
    if (!this.ready || !this.profile || this.chat.running || !this.foreground || !this.active) return false;
    try {
      if (action === 'use') {
        const row = this.profile.rows(this.allowed()).find((r: PluginRow) => r.bundle.id === id);
        if (!row || !this.pluginState(row).available) throw new Error('Unavailable');
        this.selected = row.bundle.id;
      } else {
        this.profile.change(id, action, this.allowed());
        if (this.agentSkills.some((pin: string) => pin.startsWith(id + '@'))) this.forgetPins();
      }
      this.pluginNotice = '';
      return true;
    } catch (error) {
      this.pluginNotice = '操作未生效，请检查依赖、版本和目录有效期。';
      return false;
    } finally { this.listPlugins(); }
  }

  async refreshPlugins(): Promise<void> {
    const source = this.source;
    if (!this.active || !this.foreground || !this.ready || this.chat.running || !this.profile || !source) return;
    this.ready = false;
    this.pluginNotice = '正在校验目录…';
    const task = new RequestSignal();
    this.refreshTask = task;
    try {
      const snapshot = await fetchIndex(source, task);
      if (task.isCancelled() || !this.active || !this.foreground) throw new Error('Cancelled');
      const payload = verifyIndex(snapshot, source.publicKey);
      this.profile.refresh(payload, (state: string) => this.persist(state, snapshot));
      this.forgetPins();
      this.snapshot = snapshot;
      this.listPlugins();
      this.pluginNotice = '目录已更新，变更的扩展需重新安装和启用。';
    } catch (error) {
      this.pluginNotice = '未取得可信的新版本，保留原有目录。';
    } finally {
      this.refreshTask = undefined;
      this.ready = true;
    }
  }

  private id(): SessionId {
    return { account: this.account, workspace: this.group, session: this.chat.session };
  }

  private newKey(): string { return Date.now().toString() + '-' + (++this.counter); }

  async connect(provider: Provider, label: string, toolEnabled: boolean, route?: ModelRoute,
    newSession: boolean = false): Promise<void> {
    const book = this.notebook;
    this.stopScreen();
    if (!book || this.chat.running || !this.active || (!this.enableDemo && provider instanceof LocalDemo)) throw new Error('Busy');
    this.revokeCode();
    this.ready = false;
    this.discardPlan();
    this.scheduleSignal?.cancel();
    const host = new Cordis();
    const agents = new AgentPlugin();
    const runtime = new Harness(new RdbSessionStore(book.db), provider, this.policy,
      { steps: 9, calls: 8, timeoutMs: 240000, parallel: 1, historyTokens: this.historyBudget, recovery: this.protections() });
    try {
      await host.mount([new HarnessPlugin(() => runtime)]);
      await host.mount([agents]);
      const plugins = createNativePlugins();
      if (plugins.length) await host.mount(plugins);
      if (toolEnabled) {
        await host.mount([new WorkspaceTool((op: string, data: string) => book.save(sessionKey(this.id()), op, data))]);
      }
      if (!this.active) { await host.close(); return; }
      this.unsubscribe?.();
      this.leaveAgent();
      await this.host?.close();
      if (!this.active) { await host.close(); return; }
      const changed = this.runtime !== undefined || newSession;
      this.visionAvailable = !!route && (provider instanceof LLM ? provider.imageInput !== false :
        LLM.imageSupport({ provider: route.provider, baseURL: route.baseURL, protocol: route.protocol }, route.model) !== false);
      this.screenAvailable = !!route && provider instanceof LLM && provider.imageInput === true;
      this.autoSummary = false;
      this.provider = provider;
      this.filesEnabled = false;
      this.policy.files = false;
      this.delegateEnabled = false;
      this.policy.delegate = '';
      this.planning = false;
      this.remoteClient = undefined;
      this.remoteUrl = '';
      this.agents = agents;
      this.host = host;
      this.runtime = runtime;
      this.permission = 'ask';
      this.chat.model = label;
      this.route = route ? routeKey(route) : '';
      this.destination = route?.baseURL ?? '';
      this.toolsSupported = route?.tools ?? true;
      this.mountedNative = plugins.map((plugin) => plugin.id);
      this.toolEnabled = toolEnabled;
      this.listPlugins();
      this.sessions = book.list(this.owner);
      this.needsModel = false;
      this.ready = true;
      this.select(changed ? '' : this.sessions[0]?.id ?? '');
    } catch (err) {
      await host.close();
      this.ready = this.runtime !== undefined;
      throw new Error('Connection failed');
    }
  }

  async toggleTool(value: boolean): Promise<void> {
    const host = this.host;
    const book = this.notebook;
    if ((value && !this.toolsSupported) || !host || !book || !this.ready || this.chat.running || this.toolEnabled === value) return;
    this.ready = false;
    try {
      if (value) {
        await host.mount([new WorkspaceTool((op: string, data: string) => book.save(sessionKey(this.id()), op, data))]);
      } else await host.unmount('meeting-notes');
      this.toolEnabled = value;
      this.listPlugins();
    } catch (err) { this.chat.notice = '未能切换会议助手'; }
    finally { this.ready = true; }
  }

  async planEnabled(value: boolean): Promise<void> {
    const book = this.notebook;
    const host = this.host;
    if (!host || !book || !this.ready || this.chat.running || !this.toolsSupported || this.planning === value) return;
    this.ready = false;
    try {
      if (value) await host.mount([new PlanTool((op: string, data: string) => {
        if (book.plan(sessionKey(this.id()), op, data) !== data) throw new Error('Plan conflict');
      }, this.policy)]);
      else await host.unmount('work-plan');
      this.planning = value;
    } finally { this.ready = true; }
  }

  async connectRemote(endpoint: McpEndpoint, client: McpClient = new McpClient(endpoint)): Promise<void> {
    const host = this.host;
    if (!host || !this.destination || !this.toolsSupported || !this.foreground || !this.active ||
      !this.ready || this.chat.running || this.remoteClient) throw new Error('Unavailable');
    const signal = new RequestSignal();
    this.discovery = signal;
    this.ready = false;
    try {
      const names = await client.discover(signal);
      if (signal.isCancelled() || !this.active || !this.foreground || host !== this.host) throw new Error('Closed');
      await host.mount([new ModelMcpTool(endpoint, client, names,
        (ctx, input, label, result) => this.toolResult(ctx, input, label, result))]);
      if (signal.isCancelled() || !this.active || !this.foreground || host !== this.host) {
        await host.unmount('model-mcp');
        throw new Error('Closed');
      }
      this.remoteClient = client;
      this.remoteUrl = endpoint.url;
    } catch (err) {
      client.disconnect();
      throw new Error('Remote unavailable');
    } finally { this.ready = true; this.discovery = undefined; }
  }

  async disconnectRemote(): Promise<void> {
    this.discovery?.cancel();
    if (!this.remoteClient) return;
    this.remoteUrl = '';
    this.policy.cancel();
    this.remoteClient.disconnect();
    this.remoteClient = undefined;
    this.ready = false;
    try { await this.host?.unmount('model-mcp'); }
    catch (err) { this.chat.notice = '远程工具已断开，请重连模型。'; }
    finally { this.ready = true; }
  }

  private retained?: Ticket;

  canRetain(ticket: Ticket): boolean {
    return (ticket.tool === 'mcp_call' && ticket.plugin === 'model-mcp') ||
      (ticket.plugin === 'session-files' && (ticket.tool === 'search_files' ||
        (ticket.tool === 'run_command' && ticket.input.includes('"command":"grep"'))));
  }

  reviewRemote(ticket: Ticket, allow: boolean, answer: string = '', retain: boolean = false): void {
    if (ticket === this.remoteReview) this.retained = allow && retain && this.canRetain(ticket) ? ticket : undefined;
    this.policy.decide(ticket, allow, answer);
  }

  private toolResult(ctx: Invocation, input: string, label: string, body: string): string {
    const ticket = this.retained;
    if (!ticket || ticket.turn !== ctx.turn || ticket.callId !== ctx.callId || ticket.input !== input ||
      sessionKey(ticket.session) !== sessionKey(ctx.session)) {
      return body.length <= 2048 ? body : body.slice(0, 2037).replace(/[\uD800-\uDBFF]$/, '') + '…结果已截断';
    }
    this.retained = undefined;
    const key = sessionKey(ctx.session);
    if (!this.library || key !== sessionKey(this.id()) || ctx.signal.isCancelled() || !this.policy.permitted(ticket)) {
      throw new Error('Expired result');
    }
    try {
      return this.library.archive(key, ctx.operation, label, body);
    } catch (err) {
      this.chat.notice = '本次长结果未能保留。';
      return body.slice(0, 800).replace(/[\uD800-\uDBFF]$/, '') + '\n[仅显示开头，本机保存失败。]';
    }
  }

  reconcileRemote(applied: boolean): void {
    if (!this.unresolved || this.chat.running || !this.ready || !this.runtime) return;
    try {
      this.runtime.reconcile(this.id(), this.unresolved, applied);
      this.unresolved = '';
      this.retry = false;
      this.chat.notice = '';
    } catch (err) { this.chat.notice = '核对记录写入失败'; }
  }

  private reusableTurn: string = '';
  private project(e: Fact): ChatLine | undefined {
    if (e.kind === 'model.retry') this.waitingRetry = true;
    if (e.kind === 'model.retrying' || e.kind === 'turn.closed' || e.kind === 'user.accepted') this.waitingRetry = false;
    const note = recoveryText(e.kind, e.text);
    if (note) {
      this.progress = note;
      if (e.kind === 'tool.timeout') this.previous = '';
      if (e.kind === 'model.retry' || e.kind === 'model.retrying' || e.kind === 'tool.timeout') return undefined;
      return { id: e.turn + '/' + e.seq, kind: 'status', text: note };
    }
    if (e.kind === 'user.accepted') this.reusableTurn = reusableInput(e.text) ? e.turn : '';
    if (e.kind === 'tool.requested') this.reusableTurn = '';

    if (e.kind === 'user.accepted') { this.previous = this.selected || e.text.includes('【项目指令 · ') || e.text.startsWith('【图片】') ? '' :
        e.text.startsWith('【会话目标】') ? e.text.split('\n【本轮请求】').slice(1).join('\n【本轮请求】') : e.text; this.retry = false; }
    if (e.kind === 'tool.requested') this.operations.set(e.operation, e.text);
    if (e.kind === 'history.revised' || e.kind === 'history.restored') this.chat.notice = '';
    if (e.kind === 'history.progress') { this.progress = '分段摘要 · ' + e.text; this.previous = ''; }
    if (e.kind === 'assistant.completed') this.lastAnswer = e.text;
    if (e.kind === 'model.usage') this.tokens += Number(e.text);
    const tool = this.operations.get(e.operation);
    if (tool && (fileTools.includes(tool) || ['delegate_task', 'delegate_tasks', 'ask_user'].includes(tool))) return this.fileEvent(e, tool);
    if (tool && Object.keys(agentLabels).includes(tool)) {
      const label = agentLabels[tool];
      const id = e.turn + '/' + e.seq;
      if (e.kind === 'tool.requested') this.progress = '等待确认 · ' + label;
      if (e.kind === 'approval.resolved' && e.text === 'denied') return { id, kind: 'tool', text: '已拒绝 · ' + label };
      if (e.kind === 'tool.started') {
        this.previous = '';
        this.progress = label;
        if (!['job_list','job_output','team_task_list','team_task_get','skill_list','skill','connector_list'].includes(tool)) {
          this.unresolved = e.operation;
        }
      }
      if (e.kind === 'tool.finished' || e.kind === 'tool.reconciled') {
        if (this.unresolved === e.operation) this.unresolved = '';
        this.progress = '正在整理结果';
        return { id, kind: 'tool', text: label + (e.text === 'ok' ? ' · 已返回' : e.text === 'applied' ? ' · 已核对' : ' · 未执行') };
      }
      return undefined;
    }
    if (tool === 'lsp') {
      if (e.kind === 'tool.requested') this.progress = '正在分析工作站代码';
      if (e.kind === 'tool.finished' || e.kind === 'tool.reconciled' ||
        (e.kind === 'approval.resolved' && e.text === 'denied')) {
        this.progress = '正在整理结果';
        return { id: e.turn + '/' + e.seq, kind: 'tool', text: e.text === 'ok' ? '已查询工作站代码' : '代码查询未完成' };
      }
      return undefined;
    }
    if (tool === 'mcp_call' || tool === 'plan_steps') {
      const id = e.turn + '/' + e.seq;
      if (e.kind === 'tool.requested') {
        this.progress = tool === 'mcp_call' ? '等待确认远程操作' : '正在制定计划';
        return undefined;
      }
      if (e.kind === 'approval.resolved' && e.text === 'denied') {
        return { id, kind: 'tool', text: '已拒绝工具调用' };
      }
      if (e.kind === 'tool.started') {
        this.progress = tool === 'mcp_call' ? '正在调用远程工具' : '正在记录计划';
        if (tool === 'mcp_call') { this.unresolved = e.operation; this.previous = ''; }
      }
      if (e.kind === 'tool.finished' || e.kind === 'tool.reconciled') {
        this.progress = '正在整理结果';
        if (tool === 'mcp_call') {
          this.unresolved = '';
          const label = e.kind === 'tool.reconciled' ? (e.text === 'applied' ? '已核对：远端已执行' : '已核对：远端未执行') :
            (e.text === 'ok' ? '远程工具已返回结果' : '已取消远程调用');
          return { id, kind: 'tool', text: label };
        }
        const plan = this.notebook?.plan(sessionKey(this.id()), e.operation);
        if (plan) {
          const steps = (JSON.parse(plan) as Batch).items;
          return { id, kind: 'answer', reusable: false, text: '## 行动计划\n' +
            steps.map((step: string, n: number) => (n + 1) + '. ' + step).join('\n') };
        }
      }
      return undefined;
    }
    if (e.kind === 'turn.closed') this.retry = e.text !== 'completed' && !!this.previous;
    if ((e.kind === 'tool.finished' && e.text === 'ok') || (e.kind === 'tool.reconciled' && e.text === 'applied')) {
      this.previous = '';
    }
    const projected = line(e);
    if (projected && (projected.kind === 'user' || projected.kind === 'answer')) {
      projected.reusable = !!e.turn && this.reusableTurn === e.turn;
    }
    return projected;
  }

  select(key: string): void {
    const runtime = this.runtime;
    if (!runtime || !this.ready || this.chat.running) return;
    if (key && !this.sessions.some((s: SessionSummary) => s.id === key)) return;
    this.revokeCode();
    this.revokeNext();
    this.revokeReads();
    this.retained = undefined;
    this.unsubscribe?.();
    if (this.chat.session) {
      if (this.chat.draft && this.sessions.some((s: SessionSummary) => s.id === this.chat.session)) {
        this.drafts.set(this.chat.session, this.chat.draft);
      } else this.drafts.delete(this.chat.session);
    }
    this.previous = '';
    this.retry = false;
    this.selected = '';
    this.sharing = '';
    this.clearImage();
    this.references = [];
    this.turnBudget = undefined;
    this.reviewedPrompt = '';
    this.goal = '';
    this.discardPlan();
    this.groups = [];
    this.jobNotice = '';
    this.tokens = 0;
    this.names = [];
    this.lastAnswer = '';
    this.operations.clear();
    this.progress = '';
    this.unresolved = '';
    this.leaveAgent();
    this.lastStationFailure = '';
    this.todoNotice = '';
    this.todos = { version: 0, items: [] };
    this.anchor = '';
    this.clearRules();
    this.chat.reset(key || util.generateRandomUUID(), []);
    const id = this.id();
    this.permission = runtime.permissions(id).preset;
    this.title = this.sessions.find((s: SessionSummary) => s.id === key)?.title ?? '新会话';
    this.chat.draft = this.drafts.get(key) ?? '';
    this.drafts.delete(key);
    try {
      this.reloadNames();
      this.openAgent(id);
      this.groups = this.jobStore?.list(sessionKey(id), true) ?? [];
      this.goal = this.notebook?.goal(sessionKey(id), this.route) ?? '';
      // 只自动核对已知的本地事务。网络结果未知时交由用户查证。
      for (const e of runtime.resume(id)) {
        if (fileTools.includes(e.text) || ['delegate_task', 'delegate_tasks', 'ask_user'].includes(e.text)) {
          runtime.reconcile(id, e.operation, ['edit_file', 'create_file', 'apply_patch'].includes(e.text) && !!this.documents?.written(sessionKey(id), e.operation));
        }
        if (e.text === 'save_todos') runtime.reconcile(id, e.operation, !!this.notebook?.find(sessionKey(id), e.operation));
        if (e.text === 'lsp') runtime.reconcile(id, e.operation, false);
        if (e.text === 'plan_steps') runtime.reconcile(id, e.operation, !!this.notebook?.plan(sessionKey(id), e.operation));
      }
      const lines: ChatLine[] = [];
      for (const e of runtime.readAfter(id)) {
        const row = this.project(e);
        if (row) lines.push(row);
      }
      this.retry = this.retry && !!this.previous;
      this.progress = '';
      this.reloadTodos();
      this.chat.feed.replace(lines);
      this.chat.revision++;
      const observer = new ChatObserver((e: Fact) => {
          if (id.session !== this.chat.session || !this.active) return;
          const row = this.project(e);
          if ((e.kind === 'tool.finished' && e.text === 'ok') || (e.kind === 'tool.reconciled' && e.text === 'applied')) {
            if (this.notebook?.find(sessionKey(this.id()), e.operation)) this.reloadTodos();
          }
          if (e.kind === 'assistant.completed' || e.kind === 'turn.closed') this.clearLive();
          if (row) this.chat.append(row);
        },
        (turn: string, text: string) => {
          this.pending += text;
          if (this.flush < 0) {
            this.flush = setTimeout(() => {
              this.chat.live += this.pending;
              this.pending = '';
              this.flush = -1;
            }, 48);
          }
        }
      );
      this.unsubscribe = runtime.observe(id, observer);
    } catch (err) { this.chat.notice = '读取会话失败，请重新进入。'; }
  }

  remove(key: string): void {
    if (this.chat.running || !this.ready || !this.notebook || (key === this.chat.session && this.unresolved) ||
      !this.sessions.some((item: SessionSummary) => item.id === key)) return;
    const id: SessionId = { account: this.account, workspace: this.group, session: key };
    try {
      const scheduled = this.schedule?.list().filter((task: ScheduledTask) => task.scope === sessionKey(id)) ?? [];
      this.agents?.detach(id);
      this.notebook.remove(sessionKey(id));
      for (const task of scheduled) {
        if (task.id === this.runningTask) this.scheduleSignal?.cancel();
        if (task.reminder >= 0) this.cancelReminder(task.reminder);
      }
      this.refreshQueue();
      this.drafts.delete(key);
      this.sessions = this.notebook.list(this.owner);
      if (this.chat.session === key) {
        this.chat.draft = '';
        this.select('');
      }
    } catch (err) { this.chat.notice = '删除失败，请重试。'; }
  }

  async send(confirmed: boolean = false): Promise<void> {
    if (this.authorizingComputer || this.computer || this.observing || this.windowPreview) return;
    await this.dispatch(confirmed);
  }

  private async dispatch(confirmed: boolean, windowFrame?: string, report?: ScreenReport): Promise<void> {
    const input = this.chat.draft.trim();
    const runtime = this.runtime;
    const book = this.notebook;
    if (this.unresolved || !this.active || !this.foreground || !runtime || !book || !this.ready || this.chat.running || !input) return;
    if (this.selected && !this.profile?.rows(this.allowed()).some((row: PluginRow) =>
      row.bundle.id === this.selected && this.pluginState(row).available)) {
      this.chat.notice = '扩展状态已变化，未发送。请在扩展管理重新检查并选择。';
      this.listPlugins();
      return;
    }
    const image = windowFrame ?? this.imageData;
    this.anchor = '';
    if (!this.verifyRules()) return;
    const cited = this.references.length > 0 || this.activeRules.length > 0;
    if (cited && (this.selected || image || input === '/summary')) {
      this.chat.notice = '引用资料仅限普通文本会话，请移除引用或退出当前模式。';
      return;
    }
    if (cited && !this.checkReferences()) return;
    const budget = this.turnBudget;
    if (budget && (this.selected || image || input === '/summary')) {
      this.chat.notice = '本轮预算仅适用于普通文本，请先恢复默认设置。';
      return;
    }
    const prompt = this.textPrompt(input, this.references, !!budget?.omitGoal || !!this.selected || !!image || input === '/summary');
    if (budget) {
      try {
        const preview = runtime.previewText(this.id(), prompt, budget);
        if (!preview.fits || preview.seq !== budget.expectedSeq) throw new Error('Budget changed');
      } catch (err) {
        this.sharing = '';
        this.chat.notice = '超出本轮预算或历史已变化，请重新核对上下文。';
        return;
      }
    }
    if (prompt.length > 32000) { this.chat.notice = '目标、引用与输入合计过长，请缩短内容。'; return; }
    if (image && (this.selected || input === '/summary' || !this.visionAvailable || input.length > 31990)) {
      this.chat.notice = '请在普通会话使用较短的图片问题，或先移除图片。';
      return;
    }
    const summarize = input === '/summary' && !this.selected;
    if (summarize && (!this.destination || !this.lastAnswer)) { this.chat.notice = '请先连接模型并完成至少一轮会话。'; return; }
    const key = sessionKey(this.id());
    const localWorkflow = this.plugins.some((row: PluginRow) => row.bundle.id === this.selected && row.bundle.kind === 'workflow');
    try {
      const review = image && !windowFrame ? textDigest(JSON.stringify([this.route, this.chat.model, this.imageName, image, input])) : prompt;
      if (!windowFrame && (cited || image) && this.destination && (!confirmed || this.sharing !== this.destination || this.reviewedPrompt !== review)) {
        this.sharing = this.destination;
        this.reviewedPrompt = review;
        return;
      }
      this.reviewedPrompt = '';
      if (!confirmed && (image || (this.route && !localWorkflow && this.chat.feed.totalCount() && book.route(key) !== this.route))) {
        this.sharing = this.destination;
        return;
      }
      this.sharing = '';
      book.bind(key, localWorkflow ? '' : this.route);
    } catch (error) { this.chat.notice = '会话来源校验失败，未发送。'; return; }
    this.progress = '正在处理';
    this.chat.running = true;
    this.chat.notice = '';
    this.chat.draft = '';
    try {
      // 首条消息引用本会话交付时，保留已核对的来源标题。
      const localDelivery = this.references.some((hit: ReferenceHit) => hit.kind === 'delivery' &&
        this.groups.some((group: JobGroup) => familyId(group) === hit.source));
      if (this.chat.feed.totalCount() === 0 && !localDelivery && !this.sessions.some((s: SessionSummary) => s.id === this.chat.session)) this.title = input.replace(/\s+/g, ' ').slice(0, 30);
      book.touch(this.id(), this.owner, this.title);
      this.sessions = book.list(this.owner);
      if (!report && !budget && this.autoSummary && !this.selected && !summarize && !image && this.destination && (runtime.snapshot(this.id()).compactedTurns ?? 0) > 0) {
        this.progress = '正在压缩历史';
        const compacted = await runtime.summarize(this.id(), this.newKey());
        if (compacted.status !== 'completed' || !this.active || !this.foreground) {
          this.chat.draft = input;
          this.chat.notice = '自动压缩未完成，已保留草稿。可关闭自动压缩后重试。';
          this.previous = '';
          this.retry = false;
          return;
        }
        const warning = this.summaryWarning(runtime);
        if (warning) {
          this.chat.draft = input;
          this.chat.notice = warning + '本轮尚未发送。';
          this.previous = '';
          this.retry = false;
          return;
        }
        this.progress = '正在处理';
      }
      if (report) {
        this.previous = '';
        await runtime.recordScreenResult(this.id(), this.newKey(), input, report.text, report.tokens);
      } else if (windowFrame) {
        this.previous = '';
        await runtime.submitWindow(this.id(), this.newKey(), input, windowFrame);
      } else if (image) {
        this.clearImage();
        await runtime.submitImage(this.id(), this.newKey(), input, image);
        this.previous = '';
      } else if (summarize) {
        const result = await runtime.summarize(this.id(), this.newKey());
        if (result.status === 'completed') this.chat.notice = this.summaryWarning(runtime);
        this.previous = '';
      } else if (this.selected && this.profile) {
        await runtime.submitBundle(this.id(), this.newKey(), input, this.profile, this.selected);
      } else {
        if (cited && (!this.verifyRules() || !this.checkReferences())) {
          this.chat.draft = input;
          return;
        }
        const turn = this.references.length ? util.generateRandomUUID() : this.newKey();
        if (this.references.length) this.documents?.evidence(key, turn, this.references.map((h: ReferenceHit) =>
          h.label + ' · ' + h.version.slice(0, 12)));
        await runtime.submit(this.id(), turn, prompt, budget);
        this.clearRules();
        this.references = [];
        this.turnBudget = undefined;
        if (this.previous === prompt) this.previous = input;
      }
      for (const pending of runtime.resume(this.id())) {
        if (pending.text === 'save_todos') runtime.reconcile(this.id(), pending.operation, !!book.find(key, pending.operation));
        if (pending.text === 'lsp') runtime.reconcile(this.id(), pending.operation, false);
        if (pending.text === 'plan_steps') runtime.reconcile(this.id(), pending.operation, !!book.plan(key, pending.operation));
        if (fileTools.includes(pending.text) || ['delegate_task', 'delegate_tasks', 'ask_user'].includes(pending.text)) {
          const wrote = ['edit_file', 'create_file', 'apply_patch'].includes(pending.text) && !!this.documents?.written(key, pending.operation);
          runtime.reconcile(this.id(), pending.operation, wrote);
          if (pending.text === 'apply_patch' && !wrote) this.chat.notice = '修改冲突，整组未写入。';
          if (pending.text === 'edit_file' && !wrote) this.chat.notice = '修改未生效，请检查文件和容量限制。';
          if (pending.text === 'create_file' && !wrote) this.chat.notice = '未新建文件，请检查重名或容量限制。';
        }
      }
      this.retry = this.retry && !!this.previous;
    } catch (error) {
      if (this.turnBudget) {
        this.chat.draft = input;
        this.chat.notice = '本轮未提交，请重新核对上下文。';
      } else if (this.selected) {
        this.chat.draft = input;
        this.chat.notice = '请检查扩展状态。行动清单最多 6 条，每条 120 字。';
        this.listPlugins();
      } else this.chat.notice = '任务没有正常完成，请先核对本地记录。';
    } finally {
      this.retained = undefined;
      this.clearLive();
      this.progress = '';
      this.chat.running = false;
    }
  }

  retryDraft(): void {
    if (!this.chat.running && !this.chat.draft && this.previous && !this.unresolved) {
      this.chat.draft = this.previous;
      this.retry = false;
    }
  }

  respond(token: string, allow: boolean, items: string[]): void {
    this.chat.notice = '';
    try { this.gate.respond(token, allow, items); }
    catch (err) { this.chat.notice = '待办不能为空、重复或超过 120 字。'; }
  }

  private clearLive(): void {
    clearTimeout(this.flush);
    this.flush = -1;
    this.pending = '';
    this.chat.live = '';
  }
  cancel(): void {
    this.discardWindow();
    this.retained = undefined;
    this.discardPlan();
    this.cancelRepair();
    this.pauseJobs(this.foreground ? '停止执行' : '应用转入后台');
    if (this.chat.running) this.runtime?.cancel(this.id());
    this.policy.cancel();
    this.clearLive();
  }
  visible(show: boolean): void {
    if (!show) { this.stopScreen(); this.revokeCode(); this.revokeNext(); this.revokeReads(); }
    if (!show) {
      this.closeOperators();
      this.agentRequest?.cancel();
      this.agentGroups = [];
      this.agentSkills = [];
      this.agents?.suspend();
    }
    if (show && !this.foreground) this.foregroundSince = Date.now();
    this.foreground = show;
    if (!show) { this.scheduleSignal?.cancel(); this.sharing = ''; this.refreshTask?.cancel(); this.cancel(); this.disconnectRemote(); }
  }
  dispose(): void {
    this.revokeCode();
    this.revokeReads();
    this.revokeNext();
    this.scheduleSignal?.cancel();
    this.clearImage();
    this.active = false;
    this.mountedNative = [];
    this.leaveAgent();
    this.discovery?.cancel();
    this.remoteClient?.disconnect();
    this.refreshTask?.cancel();
    this.cancel();
    this.unsubscribe?.();
    this.host?.close();
  }
}
