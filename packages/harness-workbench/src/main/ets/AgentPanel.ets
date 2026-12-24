import { IBestButton, IBestSwitch, IBestTag } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { AgentJob, AgentPreset, McpEndpoint, PluginRow, OperatorAction, ServiceInfo, TeamCard, WebCitation } from '@codelably/harness';
import { Workspace } from './Workspace';

function phaseLabel(key: string): string {
  const labels: Record<string, string> = {
    'running': '进行中', 'cancelled': '已停止', 'interrupted': '已中断', 'completed': '已完成',
    'timeout': '已超时', 'failed': '失败', 'assigned': '已认领', 'open': '待认领', 'done': '已交付'
  };
  return labels[key] ?? key;
}

@ComponentV2
struct AgentButton {
  @Require @Param label: string;
  @Param primary: boolean = false;
  @Param blocked: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    IBestButton({ text: this.label, onBtnClick: () => this.onTap(), plain: !this.primary, buttonSize: 'small', btnBorderRadius: 8,
      color: this.primary ? $r('app.color.wb_action') : $r('app.color.wb_accent'), disabled: this.blocked })
  }
}

@ComponentV2
export struct AgentPanel {
  @Require @Param desk: Workspace;
  @Param initialTab: string = '任务';
  @Param endpoints: McpEndpoint[] = [];
  @Event pluginsPage: () => void = () => {};
  @Event closePage: () => void = () => {};
  @Local private page: string = this.initialTab;
  @Local private task: string = '';
  @Local private role: string = '分析师';
  @Local private deps: string[] = [];
  @Local private hand: string = '';
  @Local private value: string = '';
  @Local private detail: string = '';
  @Local private name: string = '';
  @Local private prompt: string = '';
  @Local private nativeTools: boolean = false;
  @Local private config: string = '';
  @Local private query: string = '';
  @Local private article: string = '';
  private scroll: Scroller = new Scroller();

  aboutToDisappear(): void {
    this.desk.closeOperators();
  }

  @Builder
  grant(group: string, label: string, skill: boolean = false) {
    Row({ space: 10 }) {
      Text(label).fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
      IBestSwitch({ value: (skill ? this.desk.agentSkills : this.desk.agentGroups).includes(group),
        switchSize: 22, activeColor: $r('app.color.wb_action'), onChange: () => { this.desk.agentToggle(group, skill ? group : ''); } })
    }.width('100%').height(38)
  }

  private jump(name: string): void {
    this.page = name;
    this.hand = '';
    this.desk.agentNotice = '';
    this.scroll.scrollEdge(Edge.Top);
  }

  @Builder
  tabs() {
    Row() {
      ForEach(['任务', '团队', '技能', '预设', '服务'], (tab: string) => {
        Column({ space: 9 }) {
          Text(tab).fontSize(15).fontWeight(tab === this.page ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(tab === this.page ? $r('app.color.wb_accent') : $r('app.color.wb_muted'))
          Column().height(2).width(26).borderRadius(1)
            .backgroundColor(tab === this.page ? $r('app.color.wb_accent') : Color.Transparent)
        }.layoutWeight(1).padding({ top: 6 }).onClick(() => this.jump(tab))
      })
    }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
  }

  @Builder
  create(team: boolean) {
    Column({ space: 10 }) {
      Text(team ? '共享任务板' : '后台任务').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
      TextArea({ text: this.task, placeholder: team ? '描述需要交付的成果' : '让助手独立处理一项任务' })
        .maxLength(400).maxLines(4).height(84).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
        .onChange((v: string) => { this.task = v; })
      if (team && this.desk.agentState?.cards?.length) {
        Text('前置任务 · 可多选').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.desk.agentState?.cards ?? [], (c: TeamCard) => {
            AgentButton({ label: c.id, onTap: () => {
              this.deps = this.deps.includes(c.id) ? this.deps.filter((key: string) => key !== c.id) : this.deps.concat([c.id])
            }, primary: this.deps.includes(c.id) })
          })
        }
      }
      Row({ space: 8 }) {
        TextInput({ text: this.role, placeholder: '执行者' }).maxLength(32).layoutWeight(1).height(38).fontSize(14)
          .borderRadius(9).backgroundColor($r('app.color.wb_soft')).onChange((v: string) => { this.role = v; })
        if (this.desk.enableDemo) {
          AgentButton({ label: '填入示例', onTap: () => {
            this.task = team ? (this.desk.agentState?.cards.length ? '汇总试用反馈，整理下一版改进建议' : '梳理产品试用前需要确认的事项') :
              '整理试用计划，列出手机和笔记本的检查要点';
          } })
        }
        AgentButton({ label: team ? '添加任务' : '启动', onTap: () => {
          if (team ? this.desk.agentCard(this.task, this.deps) : this.desk.agentStart(this.task, this.role)) {
            this.task = '';
            this.deps = [];
          }
        }, primary: true, blocked: !this.task.trim() || (!team && !this.role.trim()) })
      }.width('100%')
      Text(team ? '先认领，再执行或移交。执行时将任务与前置结果交给 ' + this.desk.chat.model + '。' :
        '仅将任务和角色交给 ' + this.desk.chat.model + '，最多同时运行 3 项。离开应用会中断。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    }.width('100%')
  }

  @Builder
  job(j: AgentJob) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        IBestTag({ text: phaseLabel(j.status), color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
        Text(j.id + ' · ' + j.worker).fontSize(14).fontColor($r('app.color.wb_muted')).layoutWeight(1)
        if (j.status === 'running') { AgentButton({ label: '停止', onTap: () => { this.desk.agentJob(j.id, true); } }) }
        else {
          AgentButton({ label: this.detail === j.id ? '收起' : '查看结果', onTap: () => {
            this.detail = this.detail === j.id ? '' : j.id;
            if (!j.notified) this.desk.agentJob(j.id, false);
          } })
        }
      }.width('100%')
      Text(j.prompt).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
      if ((j.status === 'running' || this.detail === j.id) && j.output) {
        Text(j.output).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text')).width('100%').copyOption(CopyOptions.InApp)
          .padding(12).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
      }
      if (j.ended) {
        Text((j.notified ? '' : '未读 · ') + Math.ceil((j.ended - j.started) / 1000) + ' 秒' +
          (j.tokens ? ' · ' + j.tokens + ' tokens' : '') + (j.card ? ' · 关联 ' + j.card : '')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      }
      Divider().color($r('app.color.wb_border'))
    }.width('100%')
  }

  private blocked(c: TeamCard): boolean {
    return c.needs.some((id: string) => !this.desk.agentState?.cards.some((v: TeamCard) => v.id === id && v.status === 'done'));
  }

  @Builder
  card(c: TeamCard) {
    Column({ space: 9 }) {
      Row({ space: 8 }) {
        IBestTag({ text: this.blocked(c) ? '等待前置' : phaseLabel(c.status), color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
        Text(c.id + ' · ' + (c.owner || '未分配') + ' · v' + c.revision).fontSize(14).fontColor($r('app.color.wb_muted')).layoutWeight(1)
      }.width('100%')
      Text(c.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
      if (c.needs.length) { Text('依赖 ' + c.needs.join('、')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
      if (c.result) { Text(c.result).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
      if (c.job) { AgentButton({ label: '查看 ' + c.job, onTap: () => { this.jump('任务'); } }) }
      else if (c.status === 'open') {
        AgentButton({ label: '认领', onTap: () => { this.desk.agentAction(c, 'claim', this.role); }, primary: false, blocked: this.blocked(c) || !this.role.trim() })
      } else if (c.status === 'assigned') {
        Row({ space: 8 }) {
          AgentButton({ label: '执行', onTap: () => { if (this.desk.agentAction(c, 'run')) this.jump('任务'); }, primary: true })
          AgentButton({ label: '移交', onTap: () => { this.hand = c.id + 'handoff'; this.value = ''; } })
          AgentButton({ label: '提交成果', onTap: () => { this.hand = c.id + 'complete'; this.value = ''; } })
        }.width('100%')
        if (this.hand === c.id + 'handoff' || this.hand === c.id + 'complete') {
          TextInput({ text: this.value, placeholder: this.hand.endsWith('handoff') ? '接手人' : '填写成果' })
            .maxLength(this.hand.endsWith('handoff') ? 32 : 1000).onChange((v: string) => { this.value = v; })
          AgentButton({ label: '确认提交', onTap: () => {
            if (this.desk.agentAction(c, this.hand.endsWith('handoff') ? 'handoff' : 'complete', this.value)) this.hand = '';
          }, primary: true, blocked: !this.value.trim() })
        }
      }
      Divider().color($r('app.color.wb_border'))
    }.width('100%')
  }

  @Builder
  skills() {
    Text('按需加载 Skill').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
    Text('先在插件中安装并启用技能。模型只能检索已勾选版本的简介，读取正文时还要经过你的确认。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    this.grant('skill', '允许模型发现技能')
    AgentButton({ label: '管理插件', onTap: () => this.pluginsPage() })
    ForEach(this.desk.plugins.filter((r: PluginRow) => r.bundle.kind === 'skill'), (r: PluginRow) => {
      Divider().color($r('app.color.wb_border'))
      Text(r.bundle.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
      Text(r.bundle.summary).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      if (r.enabled && !r.blocked && !r.update) {
        this.grant(r.bundle.id + '@' + r.bundle.version, r.bundle.id + ' · v' + r.bundle.version, true)
        Text(r.bundle.prompt).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      } else { Text(r.blocked || (r.update ? '请在插件中核对升级' : '请在插件中安装并启用')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
    })
  }

  private save(): void {
    const list = this.desk.agentState?.presets.filter((p: AgentPreset) => p.name === this.name.trim()) ?? [];
    const base = list[list.length - 1]?.version ?? 0;
    const preset: AgentPreset = { name: this.name, version: base + 1, prompt: this.prompt, groups: this.desk.agentGroups,
      skills: this.desk.agentSkills, tools: this.nativeTools ? undefined : [] };
    if (this.desk.agentSave(JSON.stringify(preset), base)) { this.name = ''; this.prompt = ''; }
  }

  @Builder
  presets() {
    Text('会话预设').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
    Text('保存当前勾选的能力和技能版本。同名保存会新增版本，切换或回退后需重新授权。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    TextInput({ text: this.name, placeholder: '预设名称' }).maxLength(36).onChange((v: string) => { this.name = v; })
    TextArea({ text: this.prompt, placeholder: '给模型的角色与工作要求' }).height(84).maxLength(1200)
      .onChange((v: string) => { this.prompt = v; })
    Row() {
      Text('保留宿主已有工具').fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
      IBestSwitch({ value: this.nativeTools, switchSize: 22, activeColor: $r('app.color.wb_action'),
        onChange: () => { this.nativeTools = !this.nativeTools; } })
    }.width('100%')
    Text('组合 · ' + (this.desk.agentGroups.join(' / ') || '仅对话')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    Row({ space: 10 }) {
      AgentButton({ label: '保存版本', onTap: () => this.save(), primary: true, blocked: !this.name.trim() })
      AgentButton({ label: '恢复默认', onTap: () => { this.desk.agentSelect(0); }, primary: false, blocked: !this.desk.agentProfile })
      AgentButton({ label: '导入', onTap: () => { this.config = ' '; } })
    }.width('100%')
    if (this.config) {
      TextArea({ text: this.config, placeholder: '预设 JSON' }).height(120).maxLength(8192).onChange((v: string) => { this.config = v || ' '; })
      Text('导入只保存配置，请核对提示词后再启用。可长按复制上方 JSON。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      Row({ space: 10 }) {
        AgentButton({ label: '确认导入', onTap: () => { if (this.desk.agentSave(this.config, 0)) this.config = ''; }, primary: false, blocked: !this.config.trim() })
        AgentButton({ label: '关闭', onTap: () => { this.config = ''; } })
      }.width('100%')
    }
    ForEach(this.desk.agentState?.presets ?? [], (p: AgentPreset, i: number) => {
      Divider().color($r('app.color.wb_border'))
      Text(p.name + ' · v' + p.version).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
      if (p.prompt) { Text(p.prompt).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
      Text((p.groups.join(' / ') || '仅对话') + ' · ' + (p.tools ? p.tools.join(' / ') || '关闭宿主工具' : '沿用宿主工具') +
        (p.skills.length ? '\n' + p.skills.join('、') : '')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      Row({ space: 10 }) {
        AgentButton({ label: this.desk.agentState?.selected === i + 1 ? '使用中' : '使用此版本', onTap: () => { this.desk.agentSelect(i + 1); }, primary: false, blocked: this.desk.agentState?.selected === i + 1 })
        AgentButton({ label: '导出', onTap: () => { this.config = JSON.stringify(p); this.scroll.scrollEdge(Edge.Top); } })
      }.width('100%')
    })
  }

  private connected(url: string): boolean { return this.desk.agentServices.some((s: ServiceInfo) => s.url === url); }

  @Builder
  services() {
    Text('MCP 连接器').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
    Text('连接时发现工具。切换会话或离开应用会断开，每次模型外发都需确认。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    ForEach(this.endpoints, (endpoint: McpEndpoint, i: number) => {
      Text(endpoint.url).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      if (!this.connected(endpoint.url)) {
        AgentButton({ label: '连接服务', onTap: () => { this.desk.agentLink('service' + (i + 1), endpoint); }, primary: false, blocked: this.desk.agentBusy })
      }
    })
    ForEach(this.desk.agentServices, (s: ServiceInfo) => {
      Row({ space: 10 }) {
        IBestTag({ text: s.alias + ' · ' + s.tools.length + ' 个工具', color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
        if (s.tools.some((t) => t.name === 'operator_catalog')) {
          AgentButton({ label: '操作台', primary: true, blocked: this.desk.agentBusy,
            onTap: () => { this.desk.openOperators(s); } })
        }
        AgentButton({ label: '断开', onTap: () => { this.desk.agentDisconnect(s.alias); this.article = ''; } })
      }.width('100%')
      Text(s.url + '\n' + s.tools.map((t) => t.name).join(' / ')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
    })
    this.grant('connector', '允许模型调用已连接服务')
    Divider().color($r('app.color.wb_border'))
    Text('搜索与网页来源').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
    this.grant('web', '允许模型搜索和引用网页')
    if (this.desk.agentWeb) {
      Text('仅向 ' + this.desk.agentWeb + ' 发送关键词，正文只从搜索结果读取。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: '公开关键词' }).layoutWeight(1).maxLength(180).onChange((v: string) => { this.query = v; })
        AgentButton({ label: '搜索', onTap: () => { this.article = ''; this.desk.agentBrowse(this.query); }, primary: true, blocked: !this.query.trim() || this.desk.agentBusy })
      }.width('100%')
      if (this.article) {
        Row({ space: 8 }) {
          AgentButton({ label: '收起正文', onTap: () => { this.article = ''; } })
        }.width('100%')
        Text(this.article).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
      ForEach(this.desk.agentPages.slice().reverse(), (p: WebCitation) => {
        Text('[' + p.ref + '] ' + p.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).width('100%')
        Text(p.url + '\n' + p.excerpt).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp)
        Row({ space: 8 }) {
          AgentButton({ label: '读取正文', onTap: async () => { this.article = await this.desk.agentBrowse('', p.ref); this.scroll.scrollEdge(Edge.Top); }, primary: false, blocked: this.desk.agentBusy })
          AgentButton({ label: '引用到草稿', onTap: () => {
            this.desk.chat.draft += (this.desk.chat.draft ? '\n[' : '[') + p.ref + '] ' + p.title + ' ' + p.url;
            this.closePage();
          } })
        }.width('100%')
      })
    } else { Text('连接 Microsoft Learn 后，可搜索公开技术文档，按来源编号读取原文。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
    if (this.desk.agentBusy) { Text('正在请求服务…').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
  }

  build() {
    if (this.desk.operatorAlias) {
      OperatorPanel({ desk: this.desk })
    } else {
      Column({ space: 12 }) {
        Row({ space: 6 }) {
          HarnessIconButton({ icon: 'arrow-left', label: this.initialTab !== '任务' ? '返回运行检查' : '返回会话', action: () => this.closePage() })
          Text('智能体').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
          IBestTag({ text: this.desk.agentProfile || '当前会话', color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
        }.width('100%').height(44)
        this.tabs()
        if (this.desk.agentNotice) {
          Text(this.desk.agentNotice).width('100%').fontColor($r('app.color.wb_danger')).fontSize(14)
        }
        Scroll(this.scroll) {
          Column({ space: 14 }) {
            if (this.page === '任务') {
              this.create(false)
              this.grant('jobs', '允许模型管理后台任务')
              ForEach(this.desk.agentState?.jobs.slice().reverse() ?? [], (j: AgentJob) => { this.job(j) })
            } else if (this.page === '团队') {
              this.create(true)
              this.grant('team', '允许模型管理任务板')
              ForEach(this.desk.agentState?.cards ?? [], (c: TeamCard) => { this.card(c) })
            } else if (this.page === '技能') { this.skills() }
            else if (this.page === '预设') { this.presets() }
            else { this.services() }
            if (this.desk.agentProfile && this.page !== '预设') { Text('模型只能使用当前预设包含且已获授权的能力。').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%').copyOption(CopyOptions.InApp) }
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 28 })
        }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      }.padding({ left: 18, right: 18, top: 8 }).width('100%').height('100%').backgroundColor($r('app.color.wb_bg'))
    }
  }
}

@ComponentV2
struct OperatorPanel {
  @Require @Param desk: Workspace;
  @Local private kind: string = '';
  @Local private choice: string = '';
  @Local private value: string = '';
  @Local private review: string = '';
  private names: string[] = ['operator_ssh', 'operator_ptc', 'operator_document', 'operator_browser', 'operator_desktop'];
  private labels: string[] = ['SSH', '程序', '文档', '网页', '窗口'];

  private selected(): OperatorAction | undefined {
    return this.desk.operatorActions.find((item: OperatorAction) => item.operation === this.choice);
  }

  private pick(name: string, item?: OperatorAction): void {
    if (this.desk.agentBusy) return;
    this.kind = name;
    this.choice = item?.operation ?? '';
    this.value = item?.example ?? '';
    this.review = '';
    this.desk.agentNotice = '';
    this.desk.operatorResult = '';
  }

  private back(): void {
    if (this.desk.agentBusy || !this.choice) this.desk.closeOperators();
    else this.pick(this.kind);
  }

  private confirm(): void {
    const row = this.selected();
    if (row && this.review && !this.desk.agentBusy) {
      const approved = this.review;
      this.review = '';
      this.desk.runOperator(row, this.value, approved);
    }
  }

  @Builder
  note(body: string) {
    Text(body).width('100%').fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
  }

  @Builder
  actions() {
    this.note('选择已登记资源。操作在工作站执行，每次提交前都可以检查参数。')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.names, (name: string, index: number) => {
        if (this.desk.operatorActions.some((item: OperatorAction) => item.tool === name)) {
          Text(this.labels[index]).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor(this.kind === name ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
            .backgroundColor(this.kind === name ? $r('app.color.wb_tint') : Color.Transparent)
            .padding({ left: 12, right: 12, top: 11, bottom: 11 }).borderRadius(10)
            .onClick(() => { this.pick(name); })
        }
      })
    }.width('100%')
    ForEach(this.desk.operatorActions.filter((item: OperatorAction) => !this.kind || this.kind === item.tool),
      (row: OperatorAction) => {
        Row({ space: 12 }) {
          Column({ space: 4 }) {
            Text(row.title).fontSize(15).fontColor($r('app.color.wb_text'))
            Text(row.resource + ' · ' + row.operation).fontSize(12).fontColor($r('app.color.wb_muted'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          AgentButton({ label: '选择', onTap: () => this.pick(row.tool, row) })
        }.width('100%').onClick(() => this.pick(row.tool, row))
        Divider().color($r('app.color.wb_border'))
      }, (row: OperatorAction) => row.operation)
  }

  @Builder
  action() {
    Text(this.selected()?.title ?? '').fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    this.note((this.selected()?.resource ?? '') + ' · ' + this.choice)
    if (this.review) {
      this.note('以下参数将发往工作站。请检查目标和内容，执行后可能无法撤销。')
      Text(this.review).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
        .width('100%').padding(14).backgroundColor($r('app.color.wb_tint')).borderRadius(12)
      Row({ space: 12 }) {
        AgentButton({ label: '返回修改', onTap: () => { this.review = ''; } })
        AgentButton({ label: '确认执行', primary: true, onTap: () => this.confirm() })
      }
    } else if (this.desk.operatorResult) {
      this.note('工作站返回 · 外部内容仅供核对')
      Text(this.desk.operatorResult).width('100%').fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text'))
        .copyOption(CopyOptions.InApp).padding(14).backgroundColor($r('app.color.wb_tint')).borderRadius(12)
      Row({ space: 10 }) {
        AgentButton({ label: '更换操作', primary: true, onTap: () => this.pick(this.kind) })
        AgentButton({ label: '返回参数', onTap: () => { this.desk.operatorResult = ''; } })
      }
    } else if (!this.desk.agentBusy) {
      if (this.selected()?.field) {
        this.note(this.selected()?.field ?? '')
        TextArea({ text: this.value, placeholder: '请勿填写口令、令牌或其他敏感信息' })
          .height(this.kind === 'operator_ptc' ? 150 : 92).fontSize(14).maxLength(this.kind === 'operator_ptc' ? 4096 : 500)
          .onChange((v: string) => { this.value = v; })
      }
      Row({ space: 10 }) {
        AgentButton({ label: '更换操作', onTap: () => this.pick(this.kind) })
        AgentButton({ label: '核对参数', primary: true, blocked: !!this.selected()?.field && !this.value.trim(),
          onTap: () => {
            const row = this.selected();
            if (row) this.review = this.desk.operatorPreview(row, this.value);
          } })
      }
    }
  }

  build() {
    Column({ space: 16 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => this.back() })
        Text('工作站操作台').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        IBestTag({ text: this.desk.operatorAlias, color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
      }.width('100%').height(44)
      if (this.desk.agentNotice) {
        Text(this.desk.agentNotice).width('100%').fontSize(14).fontColor($r('app.color.wb_danger'))
      }
      Scroll() {
        Column({ space: 14 }) {
          if (this.desk.agentBusy) {
            this.note(this.choice ? '正在执行。停止请求后，请核对已产生的结果。' : '正在读取授权目录…')
            AgentButton({ label: '停止请求', onTap: () => this.desk.closeOperators() })
          } else if (this.choice) { this.action() }
          else { this.actions() }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
      }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.padding({ left: 18, right: 18, top: 8 }).width('100%').height('100%').backgroundColor($r('app.color.wb_bg'))
  }
}
