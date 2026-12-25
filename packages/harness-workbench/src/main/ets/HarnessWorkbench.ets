import { ScreenPoint, PcTaskTarget, screenHost, computerAvailable } from '@codelably/harness-computer';
import { RequestSignal } from '@codelably/harness-llm';
import { SpacePanel } from './SpacePanel';
import { DialoguePanel } from './DialoguePanel';
import { TodoPanel } from './TodoPanel';
import { agentLabels } from './TraceModel';
import { AgentPanel } from './AgentPanel';
import { KeyCode } from '@kit.InputKit';
import { ReferenceHit } from './References';
import { SessionBrowser } from './SessionBrowser';
import { commandChoices, composerTrigger, removeTrigger } from './Triggers';
import { MenuAction, SessionTrace, ViewTabs } from './WorkbenchViews';
import { SchedulePanel, dismissReminder } from './SchedulePanel';
import { PatchDiff } from './ProjectPanel';
import { parsePatch } from './Project';
import { BudgetPanel } from './BudgetPanel';
import { ReferencePanel } from './ReferencePanel';
import { assignments } from './SessionTools';
import { Assignment } from './Jobs';
import { JobsPanel } from './JobsPanel';
import { progressText } from './Jobs';
import { FilesPanel } from './FilesPanel';
import { McpEndpoint, RegistrySource, PluginRow, Ticket } from '@codelably/harness';
import { PluginPanel } from './PluginPanel';
import { common } from '@kit.AbilityKit';
import { IBestButton, IBestSwitch, IBestField, IBestFieldValueType, IBestIcon, IBestTag } from '@ibestservices/ibest-ui-v2';
import { ApprovalPanel, ArtifactView, HarnessComposer, HarnessIconButton, HarnessMark, HarnessTranscript } from '@codelably/harness-ui';
import { StationProject } from './ProjectStation';
import { Workspace, PcReview } from './Workspace';
import { ModelSettings } from './ModelSettings';

// 用户主动连接后仅暴露只读检索。宿主传入 remote 时优先使用宿主配置。
const learn: McpEndpoint = {
  url: 'https://learn.microsoft.com/api/mcp',
  tools: ['microsoft_docs_search', 'microsoft_docs_fetch', 'microsoft_code_sample_search'],
  modelTools: [{ name: 'microsoft_docs_search', description: '按 query 搜索 Microsoft Learn 的公开技术文档，仅使用公开关键词。',
    parameters: '{"type":"object","properties":{"query":{"type":"string"}},"required":["query"],"additionalProperties":false}' },
    { name: 'microsoft_docs_fetch', description: '读取检索结果中的 Microsoft Learn 文档。url 必须是 https://learn.microsoft.com/ 下的公开文档链接。',
      parameters: '{"type":"object","properties":{"url":{"type":"string"}},"required":["url"],"additionalProperties":false}' },
    { name: 'microsoft_code_sample_search', description: '按 query 搜索微软公开代码示例，language 可选。',
      parameters: '{"type":"object","properties":{"query":{"type":"string"},"language":{"type":"string"}},"required":["query"],"additionalProperties":false}' }]
};

// 留白由 ImageFit.Contain 产生。标记只叠在静态预览上，不能向系统传递点击。
@ComponentV2
struct DesktopPicture {
  @Param data: string = '';
  @Param point: ScreenPoint | undefined = undefined;
  @Param ratio: number = 1;
  @Param diameter: number = 24;
  @Local private boxWidth: number = 0;
  @Local private boxHeight: number = 0;

  private markerOffset(box: number, content: number, coordinate: number): number {
    return (box - content) / 2 + coordinate * content / 1000 - this.diameter / 2;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Image(this.data).width('100%').height('100%').objectFit(ImageFit.Contain)
      if (this.point && this.boxWidth > 0 && this.boxHeight > 0 && this.ratio > 0) {
        Row() {}.width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).border({ width: 3, color: '#F04C2D' })
          .outline({ width: 2, color: Color.White, radius: this.diameter / 2 + 2 })
          .position({
            x: this.markerOffset(this.boxWidth, Math.min(this.boxWidth, this.boxHeight * this.ratio), this.point.x),
            y: this.markerOffset(this.boxHeight, Math.min(this.boxHeight, this.boxWidth / this.ratio), this.point.y)
          }).hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height('100%').clip(true)
      .onAreaChange((oldArea: Area, area: Area) => {
        this.boxWidth = Number(area.width);
        this.boxHeight = Number(area.height);
      })
  }
}

@ComponentV2
export struct HarnessWorkbench {
  @Event bindBack: (handler: () => boolean) => void = () => {};
  @Param showAgent: boolean = false;
  @Event openAgent: () => void = () => {};
  @Param learnExample: boolean = false;
  /** Enable the offline provider only in a development host. */
  @Param enableDemo: boolean = false;
  @Local private setupClosed: boolean = false;
  @Param registry: RegistrySource | undefined = undefined;
  @Param requiredNative: string[] = [];
  private pluginBack: () => boolean = () => false;
  @Param services: McpEndpoint[] = [];
  @Param remote: McpEndpoint | undefined = undefined;
  @Param projects: StationProject[] = [];
  @Param account: string = 'local';
  @Param workspace: string = 'personal';
  @Param visiblePage: boolean = true;
  @Local private desk: Workspace = new Workspace();
  @Local private page: string = 'chat';
  @Local private pane: number = 0;
  @Local private search: string = '';
  @Local private answer: string = '';
  @Local private collapsed: boolean = false;
  @Local private mentionEnd: number = -1;
  @Local private openPermissions: boolean = false;
  @Local private modelMenu: boolean = false;
  @Local private preferredWidth: number = 0;
  private startWidth: number = 0;
  @Local private mention: string = '';
  @Local private searching: boolean = false;
  @Local private view: number = 0;
  @Local private taskView: boolean = false;

  private desktop: boolean = computerAvailable();
  @Param pcTarget: PcTaskTarget | undefined = undefined;
  @Monitor('page')
  leaveComputer(): void {
    if (this.page !== 'chat' && (this.desk.computer || this.desk.authorizingComputer)) this.desk.setComputer(false);
  }

  private switchComputer(enabled: boolean): void {
    if (enabled && (!this.desktop || !this.visiblePage || this.page !== 'chat')) return;
    this.desk.setComputer(enabled, this.getUIContext().getHostContext() as common.UIAbilityContext);
  }

  private submitDraft(): void {
    if (this.desk.authorizingComputer) return;
    this.view = 0;
    if (!this.desk.computer) { this.desk.send(); return; }
    if (!this.desktop || !this.visiblePage || this.page !== 'chat') return;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.desk.runScreen((signal: RequestSignal) => screenHost(context, signal, this.getUIContext(), 'model'));
  }

  @Monitor('pcTarget')
  resetPcTarget(): void {
    if (this.desk.pcProgress) this.desk.discardWindow();
    this.desk.pcCompletion = '';
  }

  @Builder
  reviewPc(ticket: PcReview) {
    Column({ space: 10 }) {
      Text(ticket.step ? '第 ' + ticket.step.toString() + ' 步 · ' + ticket.title : ticket.title)
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      if (ticket.identity) {
        Column() {
          DesktopPicture({ data: ticket.identity })
        }.width('100%').height(180).borderRadius(10).clip(true)
      } else if (ticket.preview) {
        Column() {
          DesktopPicture({ data: ticket.preview.data, point: ticket.preview.point, ratio: ticket.preview.ratio, diameter: 36 })
        }.width('100%').height(ticket.preview.step ? 128 : 96).borderRadius(10).clip(true)
      }
      Scroll() {
        Text(ticket.details).fontSize(14).lineHeight(21).width('100%').fontColor($r('app.color.wb_text'))
      }.width('100%').constraintSize({ maxHeight: 160 })
      Row({ space: 10 }) {
        IBestButton({ text: ticket.step ? '停止并接管' : '取消', plain: true, btnBorderRadius: 10,
          onBtnClick: () => { this.desk.answerPc(ticket, false); } })
        IBestButton({ text: ticket.button, color: $r('app.color.wb_action'), btnBorderRadius: 10,
          onBtnClick: () => { this.desk.answerPc(ticket, true); } })
      }
    }.width('100%').padding(14).alignItems(HorizontalAlign.Start).borderRadius(16).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  desktopReview() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        LoadingProgress().width(20).height(20).color($r('app.color.wb_action'))
        Text(this.desk.pcProgress || '正在等待授权或画面').fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1)
        IBestButton({ text: '停止并接管', plain: true, btnBorderRadius: 10,
          onBtnClick: () => { this.desk.discardWindow(); } })
      }.width('100%')
    }.width('100%').padding(14).borderRadius(16).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.wb_soft'))
  }

  private timer: number = -1;
  aboutToAppear(): void {
    this.start();
    this.bindBack(() => this.closeOverlay());
    this.timer = setInterval(() => { this.desk.runDue(); }, 1000);
  }
  // 只处理工作台的浅层导航，不能替用户确认审批或丢弃编辑器里的内容。
  private closeOverlay(): boolean {
    if (!this.visiblePage) return false;
    if (this.desk.observing) { this.desk.discardWindow(); return true; }
    if (this.desk.needsModel && !this.setupClosed) { this.setupClosed = true; return true; }
    if (this.page === 'plugins' || this.page === 'diagnostics') return this.pluginBack();
    if (this.modelMenu) this.modelMenu = false;
    else if (this.page === 'spaces' || this.page === 'dialogue' || this.page === 'list' || this.page === 'agents' || this.page === 'todos') this.page = 'chat';
    else if (this.page === 'chat' && this.view !== 0) this.view = 0;
    else return false;
    return true;
  }

  aboutToDisappear(): void { this.bindBack(() => false); clearInterval(this.timer); this.desk.dispose(); }

  @Monitor('account', 'workspace', 'registry', 'remote', 'services', 'requiredNative', 'projects', 'learnExample', 'enableDemo')
  start(): void { this.loadSpace(''); }

  private loadSpace(id: string): void {
    this.desk.dispose();
    this.mention = '';
    this.setupClosed = false;
    this.desk = new Workspace(this.account, this.workspace, this.registry, this.enableDemo, id);
    this.page = 'chat';
    this.search = '';
    this.taskView = false;
    this.view = 0;
    this.modelMenu = false;
    this.searching = false;
    this.desk.cancelReminder = (id: number) => { dismissReminder(id); };
    this.desk.visible(this.visiblePage);
    this.desk.open(this.getUIContext().getHostContext() as common.UIAbilityContext);
  }

  @Local private retain: boolean = false;

  @Monitor('desk.remoteReview')
  clearAnswer(): void {
    this.retain = false;
    this.answer = '';
    if (this.desk.remoteReview) { this.page = 'chat'; this.view = 0; }
  }

  @Computed
  get pendingApproval(): string { return this.desk.chat.awaiting; }

  @Monitor('pendingApproval')
  showApproval(): void {
    if (this.desk.chat.awaiting) { this.page = 'chat'; this.view = 0; }
  }

  @Monitor('visiblePage')
  updateVisibility(): void { this.desk.visible(this.visiblePage); if (!this.visiblePage && (this.page === 'agents' || this.page === 'plugins' || this.page === 'diagnostics' || this.page === 'models')) this.page = 'chat'; }

  private choose(id: string): void {
    if (!this.desk.ready || this.desk.chat.running) return;
    if (this.desk.chat.session !== id) this.desk.select(id);
    this.search = '';
    this.page = 'chat';
    this.taskView = false;
    this.view = 0;
    this.modelMenu = false;
    this.searching = false;
  }
  private connectors(): McpEndpoint[] {
    const endpoints: McpEndpoint[] = [];
    for (const endpoint of this.services.concat(this.remote ? [this.remote] : []).concat([learn])) {
      if (endpoint.modelTools?.length && !endpoints.some((e: McpEndpoint) => e.url === endpoint.url)) endpoints.push(endpoint);
    }
    return endpoints;
  }

  private settings(permissions: boolean = false): void {
    if (this.desk.chat.running) return;
    this.openPermissions = permissions;
    this.page = 'models';
  }

  @Builder
  rail() {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        HarnessMark({ markSize: 25 })
        Text('HCompass Harness').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Blank()
        HarnessIconButton({ icon: this.pane < 740 ? 'cross' : 'list-switch', label: '收起侧栏',
          action: () => { this.collapsed = true; this.page = 'chat'; } })
      }.height(54).width('100%').padding({ left: 8 })
      IBestButton({ icon: 'plus', text: '新会话', color: $r('app.color.wb_bg'), fontColor: $r('app.color.wb_text'),
        btnBorderRadius: 10, btnWidth: '100%', btnHeight: 42, disabled: !this.desk.ready || this.desk.chat.running,
        onBtnClick: () => this.choose('') }).border({ width: 1, color: $r('app.color.wb_border'), radius: 10 })
      Column() {
        MenuAction({ title: '智能体', icon: 'friends-o', action: () => { this.page = 'agents'; } })
        MenuAction({ title: '插件', icon: 'apps-o', action: () => { this.page = 'plugins'; } })
        if (this.showAgent) {
          MenuAction({ title: '系统智能体', icon: 'apps-o', action: () => { this.page = 'chat'; this.openAgent(); } })
        }
        MenuAction({ title: '项目空间', icon: 'cluster-o', action: () => { this.page = 'spaces'; } })
        MenuAction({ title: '自动化任务', icon: 'clock-o', action: () => { this.page = 'schedule'; } })
      }.margin({ top: 10 }).enabled(this.desk.ready && !this.desk.chat.running)
      Row() {
        Text(this.desk.space()?.name ?? '工作区').fontColor($r('app.color.wb_muted')).fontSize(14)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '76%' })
        Blank()
        HarnessIconButton({ icon: this.searching ? 'cross' : 'search', label: this.searching ? '结束搜索' : '搜索会话',
          action: () => { this.searching = !this.searching; this.search = ''; } })
      }.padding({ left: 10 }).width('100%').margin({ top: 8 })
      if (this.searching) {
        IBestField({ showLabel: false, value: this.search, placeholder: '搜索标题或消息', leftIcon: 'search',
          clearable: true, hasBorder: false, onChange: (v: IBestFieldValueType) => {
            this.search = v.toString();
          } }).borderRadius(8).clip(true)
      }
      if (this.searching) {
        MenuAction({ title: '检索消息与导出', icon: 'search', action: () => { this.desk.anchor = ''; this.page = 'dialogue'; } })
      }
      SessionBrowser({ desk: this.desk, search: this.search, choose: (id: string) => this.choose(id) })
        .layoutWeight(1)
      Row({ space: 10 }) {
        IBestIcon({ name: 'setting-o', iconSize: 21, color: $r('app.color.wb_text') })
        Text('模型与工具').fontSize(15).fontColor($r('app.color.wb_text'))
        Blank()
        IBestIcon({ name: 'arrow', iconSize: 14, color: $r('app.color.wb_muted') })
      }.width('100%').height(46).padding({ left: 8, right: 8 }).onClick(() => this.settings())
    }.alignItems(HorizontalAlign.Start).height('100%').width(this.pane < 740 ? '100%' : 260)
      .backgroundColor($r('app.color.wb_soft')).padding({ left: 12, right: 12, top: 4, bottom: 10 })
  }

  @Builder
  welcome() {
    Scroll() {
      Column({ space: 6 }) {
        HarnessMark({ markSize: 42 })
        Text('今天想完成什么？').fontSize(this.pane >= 740 ? 26 : 23).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).margin({ top: 8, bottom: 20 })
        if (this.desk.needsModel) {
          IBestButton({ text: '配置模型', btnHeight: 44, btnWidth: 148, btnBorderRadius: 12,
            color: $r('app.color.wb_action'), onBtnClick: () => { this.setupClosed = false; } })
          if (this.desk.spaceId) {
            IBestButton({ text: '返回默认工作区', plain: true, btnBorderRadius: 10, onBtnClick: () => this.loadSpace('') })
          }
        } else if (this.desk.selected) {
          Text(this.selection()).fontSize(14).fontColor($r('app.color.wb_muted'))
        }
      }.constraintSize({ maxWidth: 390 }).width('100%').padding({ top: 12, bottom: 18 })
    }.width('100%').height('100%')
  }

  @Builder
  header() {
    Row() {
      if (this.pane < 740 || this.collapsed) {
        HarnessIconButton({ icon: 'list-switch', label: '会话列表', action: () => {
          if (this.pane >= 740) this.collapsed = false;
          else if (!this.desk.chat.running) this.page = 'list';
        } })
      }
      Text(this.desk.spaceId ? (this.desk.space()?.name ?? '') + ' · ' + this.desk.title :
        this.desk.title === '新会话' && this.pane < 740 ? 'Harness' : this.desk.title)
        .fontWeight(FontWeight.Medium).fontSize(16).fontColor($r('app.color.wb_text')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.pane >= 1060 && this.desk.chat.tasks.length > 0) {
        HarnessIconButton({ icon: 'list-switch', label: '切换待办栏', action: () => { this.taskView = !this.taskView; } })
      }
      if (this.desk.todos.version > 0) {
        HarnessIconButton({ icon: 'completed-o', label: '管理待办', tint: $r('app.color.wb_accent'),
          action: () => { if (!this.desk.chat.running) this.page = 'todos'; } })
      }
      if (this.pane < 740 || this.collapsed) {
        HarnessIconButton({ icon: 'edit', label: '新会话', action: () => this.choose('') })
      }
      HarnessIconButton({ icon: 'description', label: '文件与记忆', action: () => this.openFiles() })
    }.width('100%').height(48).padding({ left: this.pane < 740 ? 4 : 20, right: 8 })
    if (this.desk.chat.revision > 0 && this.desk.chat.feed.totalCount() > 0) {
      ViewTabs({ labels: ['对话', '轨迹'], active: this.view, selectTab: (i: number) => { this.view = i; } })
        .padding({ left: 16 })
    }
  }

  private openFiles(): void {
    if (this.desk.ready && !this.desk.chat.running) this.page = 'files';
  }

  private previewAction(ticket: Ticket): string {
    if (ticket.plugin === 'harness-agent') return this.desk.agentTarget(ticket) + '\n' + ticket.input;
    if (ticket.tool === 'delegate_tasks') {
      return assignments(ticket.input).map((task: Assignment, index: number) =>
        (index + 1) + '. ' + (task.role === 'analyst' ? '分析' : '复核') +
        (task.dependsOn?.length ? '（依赖 ' + (task.dependsOn ?? []).map((n: number) => n + 1).join('、') + '）' : '') +
        ' · ' + task.task).join('\n');
    }
    if (ticket.tool === 'ask_user') return (JSON.parse(ticket.input) as Record<string, string>)['question'];
    if (ticket.tool !== 'edit_file') return ticket.target + '\n' + ticket.input;
    const change = JSON.parse(ticket.input) as Record<string, string>;
    return change['name'] + '\n− ' + JSON.stringify(change['oldText']) + '\n+ ' + JSON.stringify(change['newText']);
  }

  private actionTitle(ticket: Ticket): string {
    if (ticket.plugin === 'harness-agent') return '确认' + (agentLabels[ticket.tool] ?? '智能体操作');
    if (ticket.plugin === 'model-mcp') return '确认调用远程工具';
    const labels: Record<string, string> = {
      'list_files': '列出会话文件', 'read_file': '读取文件', 'search_files': '搜索文件',
      'ask_user': '需要你的决定', 'delegate_tasks': '委派多个子任务', 'apply_patch': '审阅多文件修改', 'edit_file': '修改文件', 'create_file': '新建文件', 'run_command': '执行只读命令', 'delegate_task': '委派子任务'
    };
    return labels[ticket.tool] ?? '确认操作';
  }

  @Builder
  remoteApproval(ticket: Ticket) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        IBestIcon({ name: 'shield-o', iconSize: 20, color: $r('app.color.wb_accent') })
        Text(this.actionTitle(ticket)).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
        IBestTag({ text: '仅本次', color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
      }.width('100%')
      Text('调用参数  ·  ' + ticket.tool).fontSize(13).fontColor($r('app.color.wb_muted'))
        .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Scroll() {
        if (ticket.tool === 'apply_patch') {
          PatchDiff({ edits: parsePatch(ticket.input) })
        } else {
          Text(this.previewAction(ticket)).fontSize(14).lineHeight(21).width('100%')
            .fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
            .padding(10).borderRadius(8).backgroundColor($r('app.color.wb_soft'))
        }
      }.constraintSize({ maxHeight: ticket.tool === 'apply_patch' ? 268 : 140 })
      if (ticket.tool === 'ask_user') {
        TextArea({ text: this.answer, placeholder: '回答将发给当前模型，请勿填写密钥或口令' })
          .maxLength(1000).maxLines(3).onChange((text: string) => { this.answer = text; })
      }
      if (this.desk.canRetain(ticket)) {
        Row({ space: 10 }) {
          Text('本次保留长结果').fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
          IBestSwitch({ value: this.retain, switchSize: 22, activeColor: $r('app.color.wb_action'),
            onChange: () => { this.retain = !this.retain; } })
        }.width('100%')
        if (this.retain) {
          Text('超过 2048 字时只发前 800 字和提示。@ → 工具结果最多保留 8 份、7 天，每份上限 262144 字。')
            .fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
        }
      }
      Text((ticket.plugin === 'harness-agent' ? (ticket.tool.startsWith('web_') || ticket.tool === 'connector_call' ?
        '参数将发往以上服务。' : ticket.tool === 'job_start' || ticket.tool === 'team_task_run' ? '将单独请求当前模型并保存结果。' :
        '仅处理本会话已授权的内容。') : ticket.tool === 'ask_user' ? '只发送本次回答。' : ticket.plugin === 'session-files' ? '仅操作本会话副本。' : ticket.plugin === 'work-delegate' ?
        (this.desk.destination ? '将额外请求模型，任务和结果保存在本机。' : '任务和结果只保存在本机。') : '以上参数将发送给远端。') + '结果将交给 ' + this.desk.chat.model +
        (this.desk.destination ? '（' + this.desk.destination + '）' : '') + '。确认 60 秒有效。')
        .fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
      Row({ space: 12 }) {
        IBestButton({ text: '拒绝', plain: true, btnBorderRadius: 8, onBtnClick: () => this.desk.reviewRemote(ticket, false) })
        IBestButton({ disabled: ticket.tool === 'ask_user' && !this.answer.trim(), text: ticket.plugin === 'session-files' || !this.desk.destination ? '确认执行' : '确认发送', btnBorderRadius: 8, color: $r('app.color.wb_action'),
          onBtnClick: () => this.desk.reviewRemote(ticket, true, this.answer, this.retain) })
      }
    }.alignItems(HorizontalAlign.Start).padding(16).width('100%').borderRadius(16).backgroundColor($r('app.color.wb_soft'))
  }

  private suggestions(): string[] {
    if (this.desk.computer || this.desk.selected || this.desk.imageData || this.desk.chat.running) return [];
    const draft = this.desk.chat.draft;
    const trigger = composerTrigger(draft, this.desk.chat.caret);
    const query = trigger?.kind === '@' ? trigger.query : undefined;
    return query !== undefined ? ['@  引用资料' + (query ? ' · 搜索「' + query + '」' : '')] : commandChoices(draft, this.desk.chat.caret);
  }

  private pick(item: string): void {
    if (!this.suggestions().includes(item) || !this.desk.ready) return;
    if (item.startsWith('@')) {
      this.mentionEnd = this.desk.chat.caret;
      this.mention = this.desk.chat.draft;
      this.page = 'references';
    } else {
      this.desk.chat.draft = removeTrigger(this.desk.chat.draft, this.desk.chat.caret, '/');
      this.desk.chat.caret = -1;
      this.openPermissions = false;
      this.page = item.split(' ')[0].slice(1);
    }
  }

  private switchModel(saved: boolean): void {
    this.modelMenu = false;
    if (this.desk.chat.draft || this.desk.references.length || this.desk.imageData || this.desk.selected || this.desk.turnBudget) {
      this.getUIContext().getPromptAction().showToast({ message: '切换前请先处理当前草稿、附件或本轮设置' });
      return;
    }
    this.view = 0;
    this.desk.quickModel(saved);
  }

  @Monitor('page', 'desk.chat.running', 'desk.chat.session')
  hideMenu(): void { this.modelMenu = false; }

  @Builder
  modelPicker() {
    Column({ space: 4 }) {
      Row() {
        Text('选择模型').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Blank()
        HarnessIconButton({ icon: 'cross', label: '关闭模型列表', action: () => { this.modelMenu = false; } })
      }.width('100%')
      if (this.enableDemo && (this.desk.destination || this.desk.savedModel)) {
        Text('切换后开启新会话，原会话保留').fontSize(13).fontColor($r('app.color.wb_muted'))
        MenuAction({ title: this.desk.destination ? '本地演示' : this.desk.savedModel, icon: 'exchange',
          action: () => this.switchModel(!this.desk.destination) })
      }
      MenuAction({ title: '会话权限', icon: 'shield-o', action: () => this.settings(true) })
      MenuAction({ title: '模型与工具', icon: 'setting-o', action: () => this.settings() })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 14, right: 10, bottom: 6 })
      .borderRadius(14).border({ width: 1, color: $r('app.color.wb_border') })
  }

  @Builder
  chat() {
    Column() {
      this.header()
      Column({ space: 10 }) {
        Column() {
          if (this.view === 1 && this.desk.chat.revision > 0 && this.desk.chat.feed.totalCount() > 0) {
            SessionTrace({ desk: this.desk, state: this.desk.chat })
          } else if (this.desk.chat.revision > 0 && this.desk.chat.feed.totalCount() > 0) {
            HarnessTranscript({ state: this.desk.chat, focusLine: this.desk.anchor, allowActions: true, suspended: !!this.desk.remoteReview || this.desk.waitingRetry,
              edit: (id: string, again: boolean) => {
                const ok = this.desk.prepareQuestion(id, again);
                this.getUIContext().getPromptAction().showToast({
                  message: ok ? '已填入输入框，发送后会在当前会话追加提问' :
                    '仅支持空闲时编辑纯文本，请先处理草稿、引用或工具操作'
                });
              } })
          } else {
            this.welcome()
          }
        }.width('100%').layoutWeight(1)
        if (this.desk.codeAccess) {
          Row({ space: 6 }) {
            IBestIcon({ name: 'shield-o', iconSize: 16, color: $r('app.color.wb_accent') })
            Text(this.desk.codeAccess).fontSize(13).fontColor($r('app.color.wb_accent')).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.desk.codeIssues > 0 && !this.desk.chat.running) {
              Text('诊断 ' + this.desk.codeIssues + ' ›').height(40).fontSize(14).fontColor($r('app.color.wb_accent'))
                .padding({ right: 2 }).focusable(true).accessibilityText('查看诊断 ' + this.desk.codeIssues + ' 项')
                .onClick(() => { this.page = 'diagnostics'; })
            }
            Text('撤销代码授权').height(40).fontSize(14).fontColor($r('app.color.wb_accent')).focusable(true)
              .onClick(() => this.desk.revokeCode())
          }.padding({ left: 9, right: 9 }).width('100%').constraintSize({ minHeight: 40 })
            .backgroundColor($r('app.color.wb_tint')).borderRadius(10)
        }
        if (this.desk.permission !== 'ask') {
          Row({ space: 8 }) {
            IBestIcon({ name: 'shield-o', iconSize: 16, color: $r('app.color.wb_accent') })
            Text(this.desk.permission === 'readOnly' ? '只读 · 模型工具受限' : '已授权 · 会话文件读取')
              .fontSize(13).fontColor($r('app.color.wb_accent')).layoutWeight(1)
            if (this.desk.permission === 'sessionRead') {
              Text('撤销授权').height(40).fontSize(14).fontColor($r('app.color.wb_accent')).focusable(true)
                .onClick(() => this.desk.revokeReads())
            } else if (!this.desk.chat.running) {
              Text('管理权限').height(40).fontSize(14).fontColor($r('app.color.wb_accent')).focusable(true)
                .onClick(() => this.settings(true))
            }
          }.padding({ left: 12, right: 12 }).width('100%').constraintSize({ minHeight: 40 })
            .backgroundColor($r('app.color.wb_tint')).borderRadius(10)
        }
        if (this.desk.chat.notice) {
          Text(this.desk.chat.notice).fontSize(14).fontColor($r('app.color.wb_danger'))
        } else if (this.pcTarget && this.desk.computer && this.desk.pcCompletion && !this.desk.chat.draft && !this.desk.observing) {
          Text(this.desk.pcCompletion).fontSize(14).fontColor($r('app.color.wb_accent'))
        }
        if (this.desk.retry && !this.desk.chat.draft && !this.desk.unresolved) {
          IBestButton({ text: '重新编辑', icon: 'replay', btnBorderRadius: 8, plain: true, buttonSize: 'small',
            color: $r('app.color.wb_accent'), onBtnClick: () => this.desk.retryDraft() })
        }
        if ((this.desk.agentAlert || this.desk.agentProfile) && !this.desk.remoteReview && !this.desk.chat.awaiting) {
          Row({ space: 8 }) {
            IBestIcon({ name: 'friends-o', color: $r('app.color.wb_accent'), iconSize: 17 })
            Text(this.desk.agentProfile || '后台任务').fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1).maxLines(1)
            Text(this.desk.agentAlert).fontSize(13).fontColor($r('app.color.wb_accent'))
            IBestIcon({ name: 'arrow', color: $r('app.color.wb_muted'), iconSize: 14 })
          }.width('100%').height(40).padding({ left: 12, right: 12 }).borderRadius(10)
            .backgroundColor($r('app.color.wb_soft')).enabled(!this.desk.chat.running).onClick(() => { this.page = 'agents'; })
        }
        if ((this.desk.groups.length || (this.desk.delegateEnabled && !this.desk.selected)) && !this.desk.remoteReview && !this.desk.chat.awaiting && !this.desk.sharing) {
          Row({ space: 8 }) {
            IBestIcon({ name: 'todo-list-o', color: $r('app.color.wb_accent'), iconSize: 17 })
            Text('任务进度').fontColor($r('app.color.wb_text')).fontSize(14).fontWeight(FontWeight.Medium)
            Blank()
            Text(this.desk.groups.length ? progressText(this.desk.groups[0]) : '并行会审').fontSize(13).fontColor($r('app.color.wb_accent'))
            IBestIcon({ name: 'arrow', color: $r('app.color.wb_muted'), iconSize: 14 })
          }.width('100%').height(42).padding({ left: 14, right: 14 }).borderRadius(12)
            .backgroundColor($r('app.color.wb_soft')).onClick(() => { this.page = 'jobs'; })
        }
        if (this.desk.activeRules.length && !this.desk.chat.running) {
          Row() {
            Text('本轮项目指令 · ' + this.desk.activeRules.length + ' 份').fontSize(14)
              .fontColor($r('app.color.wb_accent')).layoutWeight(1)
              .onClick(() => { this.page = 'budget'; })
            HarnessIconButton({ icon: 'cross', label: '移除项目指令', action: () => this.desk.clearRules() })
          }.width('100%')
        }
        if (this.desk.goal && !this.desk.selected && !this.desk.imageData && !this.desk.chat.running) {
          Text('目标 · ' + this.desk.goal).fontColor($r('app.color.wb_accent')).fontSize(13).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').onClick(() => { this.page = 'files'; })
        }
        if (this.desk.imageData) {
          Row({ space: 10 }) {
            Image(this.desk.imageData).width(50).height(50).objectFit(ImageFit.Contain).borderRadius(8)
            Text(this.desk.imageName + ' · ' + Math.ceil((this.desk.imageData.length - this.desk.imageData.indexOf(',') - 1) * 0.75 / 1024) + ' KiB · 仅本轮').fontSize(14).maxLines(2).layoutWeight(1).fontColor($r('app.color.wb_text'))
            HarnessIconButton({ icon: 'cross', label: '移除图片', action: () => this.desk.clearImage() })
          }.width('100%')
        }
        if (this.desk.remoteReview) {
          // 连续审批可能在同一帧内换票，显式重建卡片，避免沿用前一次参数和回调。
          ForEach([this.desk.remoteReview], (ticket: Ticket) => { this.remoteApproval(ticket) },
            (ticket: Ticket) => JSON.stringify([ticket.turn, ticket.callId, ticket.tool, ticket.expiresAt]))
        } else if (this.desk.unresolved && !this.desk.chat.running) {
          Text('远端执行结果未知。请先查看服务端记录，再选择核对结果。不会自动重试。')
            .fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text'))
          Row({ space: 12 }) {
            IBestButton({ text: '已核对，未执行', plain: true, btnBorderRadius: 8, onBtnClick: () => this.desk.reconcileRemote(false) })
            IBestButton({ text: '已核对，已执行', btnBorderRadius: 8, color: $r('app.color.wb_action'),
              onBtnClick: () => this.desk.reconcileRemote(true) })
          }
        } else if (this.desk.pcReview) {
          ForEach([this.desk.pcReview], (ticket: PcReview) => { this.reviewPc(ticket) },
            (ticket: PcReview) => ticket.id.toString())
        } else if (this.desk.observing) {
          this.desktopReview()
        } else if (this.desk.sharing) {
          Text((this.desk.activeRules.length ? '是否将项目指令、输入与本轮上下文发送给 ' : this.desk.turnBudget ? '是否按本轮上下文设置将输入和 ' + this.desk.references.length + ' 条引用发送给 ' : this.desk.references.length ? '是否将 ' + this.desk.references.length + ' 条引用、输入和本会话历史发送给 ' :
            this.desk.imageData ? '是否将图片、输入和本会话历史发送给 ' : '是否将当前输入和本会话历史发送给 ') + this.desk.sharing + ' 的 ' + this.desk.chat.model + '？')
            .fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text'))
          Row({ space: 12 }) {
            IBestButton({ text: '取消', plain: true, btnBorderRadius: 8, onBtnClick: () => { this.desk.sharing = ''; } })
            IBestButton({ text: '确认发送', btnBorderRadius: 8, color: $r('app.color.wb_action'),
              onBtnClick: () => { this.desk.send(true); } })
          }
        } else if (this.desk.chat.awaiting) {
          ApprovalPanel({ token: this.desk.chat.awaiting, source: this.desk.chat.origin,
            values: this.desk.chat.proposed, decide: (token: string, allow: boolean, items: string[]) => {
              this.desk.respond(token, allow, items);
            } })
        } else {
          if (this.desk.selected) {
            Row({ space: 6 }) {
              Text(this.selection()).fontSize(14).fontColor($r('app.color.wb_accent')).layoutWeight(1)
              HarnessIconButton({ icon: 'cross', label: '退出扩展', action: () => {
                if (!this.desk.chat.running) this.desk.selected = '';
              } })
            }.width('100%').padding({ left: 14 }).borderRadius(14).backgroundColor($r('app.color.wb_tint'))
          }
          if (this.desk.chat.running && this.desk.progress) {
            Row({ space: 8 }) {
              IBestIcon({ name: 'clock-o', iconSize: 16, color: $r('app.color.wb_accent') })
              Text(this.desk.progress).fontSize(13).fontColor($r('app.color.wb_accent')).layoutWeight(1)
              if (this.desk.waitingRetry) {
                Text('停止重试').fontColor($r('app.color.wb_accent')).fontSize(14).height(40).focusable(true)
                  .onClick(() => this.desk.cancel())
              }
            }.width('100%').padding({ left: 10, right: 10 }).backgroundColor($r('app.color.wb_tint')).borderRadius(10)
          } else if (this.desk.permission === 'ask' && !this.desk.selected && (this.desk.planning || this.desk.remoteUrl || this.desk.filesEnabled || this.desk.delegateEnabled)) {
            Text((this.desk.planning ? '多步计划已启用  ' : '') + (this.desk.remoteUrl ? 'MCP 已连接  ' : '') +
              (this.desk.filesEnabled ? '会话文件 ' + this.desk.names.length + '  ' : '') + (this.desk.delegateEnabled ? '可委派子任务' : ''))
              .fontSize(13).fontColor($r('app.color.wb_accent'))
          }
          if (this.desk.references.length && !this.desk.chat.running) {
            Scroll() {
              Row({ space: 6 }) {
                ForEach(this.desk.references, (hit: ReferenceHit, index: number) => {
                  Row() {
                    Text('@' + (index + 1) + ' ' + hit.label).fontSize(14).fontColor($r('app.color.wb_accent')).maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 180 })
                      .onClick(() => { this.page = 'references'; })
                    HarnessIconButton({ icon: 'cross', label: '移除引用 ' + hit.label, action: () => {
                      const remaining = this.desk.references.filter((v: ReferenceHit, i: number) => i !== index);
                      if (!this.desk.setReferences(this.desk.chat.session, remaining)) {
                        this.getUIContext().getPromptAction().showToast({ message: '引用已变化，请重新核对资料' });
                      }
                    } })
                  }.padding({ left: 12 }).borderRadius(12).backgroundColor($r('app.color.wb_tint'))
                }, (hit: ReferenceHit, index: number) => index + '/' + hit.label)
              }
            }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start).height(44)
          }
          if (this.modelMenu) { this.modelPicker() }
          HarnessComposer({ suggestions: this.suggestions(), pick: (item: string) => this.pick(item),
            showTools: !this.desk.computer, tools: () => this.openFiles(), state: this.desk.chat, showReferences: !this.desk.computer && !this.desk.selected && !this.desk.imageData,
            references: () => { this.page = 'references'; }, submit: () => this.submitDraft(),
            cancel: () => this.desk.cancel(), models: () => { this.modelMenu = !this.modelMenu; } }).enabled(this.desk.ready && !this.desk.authorizingComputer)
          Row({ space: 6 }) {
            if (this.desktop && this.desk.ready && !this.desk.chat.running && !this.desk.selected && !this.desk.imageData) {
              IBestSwitch({ value: this.desk.computer, switchSize: 19, disabled: this.desk.authorizingComputer || !this.desk.screenAvailable,
                activeColor: $r('app.color.wb_action'), onChange: (value: boolean | string | number) => { this.switchComputer(value === true); } })
                .accessibilityText('电脑使用')
              Text('电脑使用').fontSize(13).fontColor($r('app.color.wb_text')).height(32)
                .onClick(() => { if (this.desk.screenAvailable && !this.desk.authorizingComputer) this.switchComputer(!this.desk.computer); })
              if (this.desk.computer && this.pcTarget) {
                IBestButton({ text: '操作控件', buttonSize: 'small', plain: true, btnBorderRadius: 9,
                  color: $r('app.color.wb_action'), onBtnClick: () => {
                    if (this.pcTarget && this.visiblePage && this.page === 'chat') this.desk.runPcTask(this.pcTarget);
                  } })
              }
            }
            Text(this.desk.authorizingComputer ? '正在申请主屏共享…' :
              this.desk.computer ? '主屏共享中 · 按需发送画面给 ' + this.desk.chat.model :
                this.desktop && this.desk.screenAvailable && !this.desk.selected && !this.desk.imageData ?
                  '开启即共享主屏 · 按需发图给当前模型' : this.desktop && !this.desk.screenAvailable && this.desk.destination && !this.desk.imageData && !this.desk.selected ?
              '需支持图片的模型' : this.desk.selected ? '点击 × 退出扩展' : this.enableDemo && !this.desk.destination ? '本地演示 · 不调用在线模型' : '在线模型 · 请核对生成的内容')
              .fontSize(12).fontColor($r('app.color.wb_muted')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (!this.desk.computer && !this.desk.chat.running && this.desk.ready) {
              if (!this.desk.selected && !this.desk.imageData && this.desk.chat.draft.trim() !== '/summary') {
                Text(this.desk.turnBudget ? '本轮上下文 · 已应用' : '本轮上下文 ›').height(32)
                  .fontSize(14).fontColor($r('app.color.wb_accent')).fontWeight(FontWeight.Medium)
                  .onClick(() => { this.page = 'budget'; })
              } else if (this.desk.turnBudget) {
                Text('恢复默认预算').height(32).fontColor($r('app.color.wb_accent')).fontSize(14)
                  .onClick(() => { this.desk.turnBudget = undefined; })
              }
            }
          }.width('100%')
        }
      }.layoutWeight(1).width('100%').constraintSize({ maxWidth: 780 })
        .padding({ left: this.pane < 740 ? 16 : 30, right: this.pane < 740 ? 16 : 30, top: 6, bottom: 14 })
    }.height('100%').layoutWeight(1)
  }

  private selection(): string {
    const row = this.desk.plugins.find((r: PluginRow) => r.bundle.id === this.desk.selected);
    if (!row) return '';
    return row.bundle.title + (row.bundle.kind === 'skill' ? ' · ' + this.desk.chat.model : ' · 本机执行，保存需确认');
  }

  @Builder
  panel() {
    if (this.page === 'spaces') {
      SpacePanel({ desk: this.desk, stations: this.projects, open: (id: string) => this.loadSpace(id),
        history: () => { this.search = ''; this.desk.anchor = ''; this.page = 'dialogue'; }, close: () => { this.page = 'chat'; } })
    } else if (this.page === 'dialogue') {
      DialoguePanel({ desk: this.desk, initial: this.search, close: () => { this.page = 'chat'; this.view = 0; } })
    } else if (this.page === 'schedule') {
      SchedulePanel({ desk: this.desk, close: () => { this.page = 'chat'; } })
    } else if (this.page === 'budget') {
      BudgetPanel({ desk: this.desk, exitPage: () => { this.page = 'chat'; } })
    } else if (this.page === 'references') {
      ReferencePanel({ desk: this.desk, mention: this.mention, mentionEnd: this.mentionEnd, exitPage: () => {
        this.mention = '';
        this.page = 'chat';
      } })
    } else if (this.page === 'agents') {
      AgentPanel({ desk: this.desk, pluginsPage: () => { this.page = 'plugins'; }, endpoints: this.connectors(),
        closePage: () => { this.page = 'chat'; } })
    } else if (this.page === 'todos') {
      TodoPanel({ desk: this.desk, close: () => { this.page = 'chat'; } })
    } else if (this.page === 'jobs') {
      JobsPanel({ desk: this.desk, exitPage: () => { this.page = 'chat'; } })
    } else if (this.page === 'files') {
      FilesPanel({ desk: this.desk, exitPage: () => { this.page = 'chat'; } })
    } else if (this.page === 'plugins' || this.page === 'diagnostics') {
      PluginPanel({ requiredNative: this.requiredNative, endpoints: this.connectors(),
        bindBack: (callback: () => boolean) => { this.pluginBack = callback; },
        diagnostics: this.page === 'diagnostics', desk: this.desk, projects: this.desk.mappedStations(this.projects), registry: this.registry, remote: this.remote ?? (this.learnExample ? learn : undefined),
        closePage: () => { this.page = 'chat'; } })
    } else if (this.page === 'models') {
      ModelSettings({ desk: this.desk, openPermissions: this.openPermissions, remote: this.remote ?? (this.learnExample ? learn : undefined), exitPage: () => { this.page = 'chat'; } })
    }
  }

  private panelWidth(): number {
    const rail = this.pane >= 1280 && !this.collapsed;
    const width = this.preferredWidth || Math.min(660, this.pane * (rail ? 0.38 : 0.48));
    return Math.max(360, Math.min(width, this.pane - (rail ? 732 : 472)));
  }

  @Builder
  workbench() {
    Stack({ alignContent: Alignment.Start }) {
      Row() {
        if ((this.page === 'chat' || this.pane >= 1280) && this.pane >= 740 && !this.collapsed) {
          Column() { this.rail() }.enabled(this.page === 'chat')
          Divider().vertical(true).strokeWidth(0.5).color($r('app.color.wb_border'))
        }
        if (this.page === 'chat' || this.page === 'list' || this.pane >= 1000) {
          Row() { this.chat() }.layoutWeight(1).height('100%').enabled(this.page === 'chat')
        }
        if (this.page !== 'chat' && this.page !== 'list') {
          if (this.pane >= 1000) {
            Stack() {
              Divider().vertical(true).strokeWidth(1).color($r('app.color.wb_border'))
              Column().height(32).width(4).borderRadius(2).backgroundColor($r('app.color.wb_muted'))
            }.width(12).height('100%').hoverEffect(HoverEffect.Auto).accessibilityText('拖动调整面板宽度')
              .gesture(PanGesture({ direction: PanDirection.Horizontal })
                .onActionStart(() => { this.startWidth = this.panelWidth(); })
                .onActionUpdate((event: GestureEvent) => { this.preferredWidth = Math.max(360, this.startWidth - event.offsetX); }))
          }
          Row() { this.panel() }.justifyContent(FlexAlign.Center).height('100%')
            .width(this.pane >= 1000 ? this.panelWidth() : '100%')
        } else if (this.pane >= 1060 && !this.taskView && this.desk.chat.tasks.length > 0) {
          Scroll() { ArtifactView({ items: this.desk.todos.items.map((item) => (item.done ? '✓ ' : '') + item.title) }) }
            .width(268).height('100%').align(Alignment.Top).padding({ right: 16, top: 56 })
        }
      }.width('100%').height('100%')
      if (this.pane < 740 && this.page === 'list') {
        Column().width('100%').height('100%').backgroundColor('#55000000')
          .onClick(() => { this.page = 'chat'; })
        Column() { this.rail() }.width(Math.min(330, this.pane * 0.84)).height('100%')
          .transition(TransitionEffect.move(TransitionEdge.START))
      }
    }.width('100%').height('100%')
  }

  build() {
    Stack() {
      if (this.desk.needsModel) {
        if (this.setupClosed || !this.visiblePage) {
          this.welcome()
        } else {
          ModelSettings({ desk: this.desk, onboarding: true, exitPage: () => { this.setupClosed = true; } })
        }
      } else if (!this.desk.ready && !this.desk.chat.session) {
        if (this.desk.chat.notice) {
          Text(this.desk.chat.notice).fontColor($r('app.color.wb_danger')).padding(24)
        } else { HarnessMark({ markSize: 42 }) }
      } else { this.workbench() }
    }.width('100%').height('100%').backgroundColor($r('app.color.wb_bg'))
    .onKeyEvent((event: KeyEvent) => {
      if (event.type !== KeyType.Down || event.keyCode !== KeyCode.KEYCODE_ESCAPE) return false;
      return this.closeOverlay();
    })
    .onAreaChange((oldArea: Area, area: Area) => {
      this.pane = Number(area.width);
      if (this.pane >= 740 && this.page === 'list') this.page = 'chat';
    })
  }
}
