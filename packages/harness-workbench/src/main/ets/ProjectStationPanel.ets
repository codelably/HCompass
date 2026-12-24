import { localRuntime } from './SessionTools';
import { CaseHistoryPanel } from './CaseHistoryPanel';
import { StationPolicyView } from './StationPolicyView';
import { StationTerminalPanel } from './StationTerminalPanel';
import { StationLanguagePanel } from './StationLanguagePanel';
import { IBestButton, IBestIcon, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { VerificationPlan, ProjectStation, StationProject, StationCommand, CommandChoice } from './ProjectStation';
import { StationFile, StationRequest } from './Workstation';
import { Workspace } from './Workspace';
import { ViewTabs } from './WorkbenchViews';

@ComponentV2
export struct ProjectStationPanel {
  @Param diagnostics: boolean = false;
  @Event backToChat: () => void = () => {};
  @Require @Param session: string;
  @Require @Param desk: Workspace;
  @Require @Param projects: StationProject[];
  @Local private station: ProjectStation = new ProjectStation(this.desk);
  @Local private tab: number = 0;
  @Local private command: StationCommand | undefined = undefined;
  @Local private choice: CommandChoice | undefined = undefined;
  @Local private file: StationFile | undefined = undefined;
  @Local private approval: string = '';
  private revision: string = '';
  private runToken: string = '';
  private scroller: Scroller = new Scroller();
  private logs: Scroller = new Scroller();

  @Monitor('session')
  sessionChanged(): void { this.reset(); }

  private reset(): void {
    this.station.close();
    this.clear();
    this.tab = 0;
  }

  @Monitor('station.output')
  tail(): void {
    if (this.station.following) this.logs.scrollEdge(Edge.Bottom);
  }

  aboutToAppear(): void {
    if (this.diagnostics) this.openIssues();
  }

  private async openIssues(): Promise<void> {
    await this.station.reopenDiagnostics(this.projects);
    if (this.station.language) this.tab = 3;
  }

  aboutToDisappear(): void { this.reset(); }

  private clear(confirmed: boolean = false): void {
    if (!confirmed) this.station.discardRun();
    this.runToken = '';
    this.command = undefined;
    this.choice = undefined;
    this.file = undefined;
    this.approval = '';
  }

  private async confirm(): Promise<void> {
    const token = this.runToken;
    const file = this.file;
    const action = this.approval;
    this.clear(action === 'run');
    if (action === 'run') {
      if (!token) return;
      this.tab = 2;
      await this.station.start(token);
    } else if (file && action === 'read') {
      await this.station.copy(file);
    } else if (action) await this.station.cancel(action);
  }

  private status(state: string, detail: string): string {
    if (detail === 'timeout') return '已超时';
    if (detail === 'limit') return '资源超限';
    if (detail === 'cleanup') return '副本清理失败';
    if (detail === 'changed') return '版本已变化';
    if (state === 'failed' && /^exit [0-9]+$/.test(detail)) return '失败 · 退出码 ' + detail.slice(5);
    const labels: string[] = ['排队中','运行中','正在停止','已取消','已完成','失败','已中断'];
    return labels[['queued','running','stopping','cancelled','passed','failed','interrupted'].indexOf(state)] ?? '未知';
  }

  @Builder
  note(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  header(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  projectsList() {
    this.header('选择项目')
    this.note('连接时使用该项目的凭据，获取命令、参数选项和授权文件清单。不会自动执行命令。')
    ForEach(this.projects, (project: StationProject) => {
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          IBestIcon({ name: 'todo-list-o', iconSize: 21, color: $r('app.color.wb_accent') })
          Text(project.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
          IBestButton({ text: this.station.active?.url === project.url ? '连接中' : '连接',
            buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
            disabled: this.station.busy, onBtnClick: () => { this.station.connect(project); } })
        }.width('100%')
        this.note(project.url)
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(12)
        .border({ width: 1, color: $r('app.color.wb_border') })
    })
  }

  @Builder
  approvalCard() {
    Column({ space: 12 }) {
      if (this.approval === 'run' && this.command && this.choice) {
        this.header('确认在工作站执行？')
        this.note('开发机 · ' + (this.station.active?.title ?? '') + ' · ' + (this.station.active?.url ?? ''))
        Text(this.command.title + ' · ' + this.choice.title).fontSize(16).fontColor($r('app.color.wb_accent'))
        this.note(this.command.id + ' / ' + this.choice.id + ' · 限时 ' + this.command.timeoutMs / 1000 + ' 秒')
        if (this.station.catalog?.isolation) {
          StationPolicyView({ policy: this.station.catalog.isolation })
        }
        this.note('核对版本 ' + this.revision.slice(0, 12) + (this.station.catalog?.isolation ? '。' : '。命令以开发机进程权限执行。') +
          (this.command.publishOutput ? '设备会读取本次标准输出和错误输出。' : '只返回运行状态。'))
      } else if (this.file) {
        this.header('导入当前会话？')
        this.note(this.file.name + '\nSHA-256 ' + this.file.sha256)
        this.note('不会覆盖同名文件。已授权会话读取时，模型也可以读取此副本。')
      } else {
        this.header('停止本次任务？')
        this.note('任务 ' + this.approval + ' 将被取消或终止。已写入的内容不会撤回。')
      }
      Row({ space: 10 }) {
        IBestButton({ text: '返回', btnWidth: '100%', btnBorderRadius: 8, plain: true,
          onBtnClick: () => this.clear() }).layoutWeight(1)
        IBestButton({ text: this.approval === 'run' ? '确认执行' : this.file ? '确认导入' : '确认停止',
          btnWidth: '100%', btnBorderRadius: 8, disabled: this.station.busy, color: $r('app.color.wb_action'),
          onBtnClick: () => { this.confirm(); } }).layoutWeight(2)
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor($r('app.color.wb_soft')).borderRadius(12)
  }

  private baselineText(plan: VerificationPlan): string {
    const result = plan.baseline;
    if (!result) return '当前提交还没有验证记录';
    if (result.state === 'pending') return '验证未结束，请稍后刷新或在开发机检查';
    if (result.failure) {
      return '通过 ' + result.failure.passed + ' 项 · 失败 ' + result.failure.failed + ' 项' +
        (result.failure.skipped ? ' · 跳过 ' + result.failure.skipped + ' 项' : '');
    }
    if (result.state === 'failed') {
      const stages: string[] = ['checkout', 'baseline', 'test', 'install', 'build', 'integrity', 'cleanup'];
      return ['检出', '基线检查', '测试', '依赖安装', '构建', '完整性检查', '清理'][stages.indexOf(result.phase ?? '')] +
        '失败，请在开发机检查';
    }
    return '测试通过 ' + result.passed + ' 项' + (result.skipped ? '，跳过 ' + result.skipped + ' 项' : '') +
      (result.built ? ' · ' + plan.kind.toUpperCase() + ' 构建通过' : ' · 未构建') +
      (result.retried ? '（复跑通过）' : '');
  }

  @Builder
  baselineCard(plan: VerificationPlan) {
    Column({ space: 7 }) {
      this.header(plan.title + (plan.runner === 'local' ? ' · Hvigor 本地' : plan.runner === 'device' ? ' · Hypium 模拟器' : ''))
      this.note('提交 ' + plan.head.slice(0, 10) + ' · 方案 ' + plan.id.slice(0, 12))
      Text(this.baselineText(plan)).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor(plan.baseline?.state === 'failed' ? $r('app.color.wb_danger') : $r('app.color.wb_text'))
      if (plan.baseline?.failure) {
        Text('用例 #' + plan.baseline.failure.index +
          (plan.baseline.failure.kind === 'assertion' ? ' · 断言失败' : ' · 执行失败'))
          .fontSize(14).fontColor($r('app.color.wb_text'))
        if (plan.baseline.failure.source) {
          this.note(plan.baseline.failure.source.name + ' · ' + plan.baseline.failure.source.line +
            ':' + plan.baseline.failure.source.column)
          if (this.station.language) {
            IBestButton({ text: '定位失败行', buttonSize: 'small', plain: true, btnBorderRadius: 8,
              disabled: this.station.busy, onBtnClick: () => {
                this.tab = 3;
                this.station.locateFailure();
              } })
          }
        } else {
          this.note('未匹配到当前授权的测试源码，请在开发机查看报告。')
        }
      }
      this.note('基线验证只检查 Git 提交，不含会话副本和本地修改。')
      if (plan.runner && this.station.caseEnabled) {
        IBestButton({ text: '验证记录与对比', buttonSize: 'small', plain: true, btnBorderRadius: 8,
          disabled: this.station.busy, onBtnClick: () => { this.station.showCases(); } })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor($r('app.color.wb_soft')).borderRadius(12)
  }

  private platform(value: string): string {
    if (value === 'win32') return 'Windows';
    if (value === 'darwin') return 'macOS';
    return value === 'linux' ? 'Linux' : value;
  }

  private missing(keys: string[]): string {
    const labels: Record<string, string> = { 'files': '副本隔离', 'read-only': '只读限制', 'network': '网络隔离',
      'tree': '进程树回收', 'limits': '资源限额' };
    return keys.map((key: string) => labels[key]).join('、');
  }

  @Builder
  commands() {
    if (this.station.catalog?.execution) {
      Column({ space: 6 }) {
        this.header('执行环境')
        this.note(localRuntime())
        this.note('工作站 · ' + this.platform(this.station.catalog.execution.platform) + ' · Node.js ' + this.station.catalog.execution.node)
        if (!this.station.catalog.isolation) {
          this.note('命令使用工作站权限。文件与网络未隔离，无进程树回收保证或资源限额。')
        }
        if (this.station.catalog.terminalMissing) {
          this.note('终端不可用，缺少' + this.missing(this.station.catalog.terminalMissing) + '。')
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
    }
    if (this.station.catalog?.verification) {
      this.baselineCard(this.station.catalog.verification)
    }
    if (this.station.catalog?.isolation) {
      StationPolicyView({ policy: this.station.catalog.isolation })
    } else {
      this.note('只运行工作站提供的命令。选择参数组合后核对执行范围。')
    }
    ForEach(this.station.catalog?.commands ?? [], (item: StationCommand) => {
      Column({ space: 10 }) {
        this.header(item.title)
        if (item.missing) { this.note('无法运行，缺少' + this.missing(item.missing) + '。可继续浏览已授权文件。') }
        this.note(item.id + ' · ' + item.timeoutMs / 1000 + ' 秒 · ' + (item.publishOutput ? '实时输出' : '仅状态'))
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(item.variants, (option: CommandChoice) => {
            Row() {
              IBestButton({ text: option.title, buttonSize: 'small', plain: true, btnBorderRadius: 8,
                color: $r('app.color.wb_accent'), disabled: this.station.busy || !!item.missing, onBtnClick: () => {
                  this.runToken = this.station.previewRun(item, option);
                  if (!this.runToken) return;
                  this.command = item;
                  this.choice = option;
                  this.revision = this.station.catalog?.revision ?? '';
                  this.approval = 'run';
                  this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
                } })
            }.margin({ right: 8, bottom: 6 })
          })
        }.width('100%')
      }.padding(14).width('100%').alignItems(HorizontalAlign.Start).borderRadius(10)
        .border({ width: 1, color: $r('app.color.wb_border') })
    })
  }

  @Builder
  files() {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        this.header('监听文件变化')
        this.note('每 3 秒核对清单，离开工作站自动停止。')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      IBestSwitch({ value: this.station.watching, switchSize: 21, activeColor: $r('app.color.wb_action'),
        onChange: () => { this.station.watching = !this.station.watching; } })
    }.width('100%')
    if (!this.station.catalog?.files.length) { this.note('当前没有可导入的文件。') }
    ForEach(this.station.catalog?.files ?? [], (file: StationFile) => {
      Row({ space: 8 }) {
        Column({ space: 5 }) {
          Text(file.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          this.note('SHA-256 · ' + file.sha256.slice(0, 12))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        IBestButton({ text: this.desk.names.includes(file.name) ? '已有副本' : '导入', buttonSize: 'small',
          plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
          disabled: this.desk.names.includes(file.name) || !file.length || this.station.busy, onBtnClick: () => {
            this.file = file;
            this.approval = 'read';
            this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
          } })
      }.width('100%').padding(12).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
    })
  }

  @Builder
  history() {
    if (this.station.page) {
      Row({ space: 8 }) {
        Text('#' + this.station.page.jobId + '  ' + this.station.title(this.station.page.command, this.station.page.variant))
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(this.status(this.station.page.state, this.station.page.detail)).fontSize(14)
          .fontColor(this.station.page.state === 'failed' ? $r('app.color.wb_danger') : $r('app.color.wb_accent'))
      }.width('100%')
      Scroll(this.logs) {
        Text(this.station.logText() || '等待工作站输出…').width('100%')
          .fontSize(13).fontFamily('monospace').lineHeight(21).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      }.width('100%').height(162).align(Alignment.TopStart).padding(12).borderRadius(10)
        .backgroundColor($r('app.color.wb_soft'))
      if (this.station.logCount() > 1) {
        Row({ space: 10 }) {
          IBestButton({ text: '上一段', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.logIndex === 0, onBtnClick: () => {
              this.station.pause(true);
              this.station.logIndex--;
              this.logs.scrollEdge(Edge.Top);
            } })
          Text((this.station.logIndex + 1) + ' / ' + this.station.logCount()).fontSize(13).fontColor($r('app.color.wb_muted'))
          IBestButton({ text: '下一段', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.logIndex >= this.station.logCount() - 1, onBtnClick: () => {
              this.station.logIndex++;
              this.logs.scrollEdge(Edge.Top);
            } })
        }.width('100%').justifyContent(FlexAlign.Center)
      }
      Row({ space: 8 }) {
        if (this.station.following) {
          IBestButton({ text: '暂停跟随', plain: true, btnBorderRadius: 8, buttonSize: 'small',
            onBtnClick: () => { this.station.pause(true); } })
        } else if (this.station.page.more || ['queued','running','stopping'].includes(this.station.page.state)) {
          IBestButton({ text: '继续跟随', plain: true, btnBorderRadius: 8, buttonSize: 'small',
            onBtnClick: () => { this.station.pause(false); } })
        }
        Blank()
        if (['queued','running'].includes(this.station.page.state)) {
          IBestButton({ text: '停止任务', btnBorderRadius: 8, buttonSize: 'small', plain: true,
            color: $r('app.color.wb_danger'), onBtnClick: () => { this.approval = this.station.page?.requestId ?? ''; } })
        }
      }.width('100%')
    }
    this.header('本会话最近任务')
    if (!this.station.recent.length) { this.note('运行命令后可在这里查看任务记录。') }
    ForEach(this.station.recent, (row: StationRequest) => {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(row.command && row.variant ? this.station.title(row.command, row.variant) : '项目任务')
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          this.note('请求 ' + row.requestId.slice(0, 12))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        IBestButton({ text: '查看日志', plain: true, color: $r('app.color.wb_accent'), buttonSize: 'small',
          btnBorderRadius: 8, disabled: this.station.busy, onBtnClick: () => {
            this.station.load(row.requestId);
            this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
          } })
      }.width('100%')
    })
  }

  private tabs(): string[] {
    const names: string[] = ['命令', '文件', '运行记录'];
    if (this.station.language) names.push('代码');
    if (this.station.catalog?.terminal) names.push('终端');
    return names;
  }

  build() {
    Scroll(this.scroller) {
      Column({ space: 14 }) {
        if (this.station.notice) { this.note(this.station.notice) }
        if (!this.station.catalog) {
          this.projectsList()
        } else {
          Row({ space: 10 }) {
            Column({ space: 5 }) {
              this.header(this.station.active?.title ?? '')
              this.note(this.station.active?.url ?? '')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            IBestButton({ text: '切换项目', buttonSize: 'small', plain: true, btnBorderRadius: 8,
              color: $r('app.color.wb_accent'), onBtnClick: () => { this.desk.revokeCode(); this.reset(); } })
          }.width('100%')
          if (this.approval) {
            this.approvalCard()
          } else {
            ViewTabs({ labels: this.tabs(), active: this.tab, selectTab: (v: number) => { if (this.tab !== v) this.station.clearLanguage(); this.tab = v; } })
            if (this.tab !== 2 && this.tabs()[this.tab] !== '终端') {
              Row() {
                Text('版本 · ' + this.station.catalog.revision.slice(0, 12)).fontSize(13).fontColor($r('app.color.wb_muted'))
                Blank()
                IBestButton({ text: '刷新', plain: true, btnBorderRadius: 8, buttonSize: 'small',
                  disabled: this.station.busy, onBtnClick: () => { this.station.refresh(); } })
              }.width('100%')
              if (this.station.changes.length) { Text(this.station.changes.join('\n')).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_accent')) }
            }
            if (this.tab === 0 && this.station.caseHistory) {
              CaseHistoryPanel({ station: this.station, page: this.station.caseHistory,
                openSource: () => { this.tab = 3; this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }); },
                backToChat: () => this.backToChat(), scrollTop: (): void => { this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }); } })
            } else if (this.tab === 0) { this.commands() }
            else if (this.tab === 1) { this.files() }
            else if (this.tabs()[this.tab] === '终端') { StationTerminalPanel({ station: this.station }) }
            else if (this.tab === 3) { StationLanguagePanel({ station: this.station, desk: this.desk,
              scrollTop: (): void => this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }),
              reselectCases: () => { this.tab = 0; this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }); }, backToChat: () => this.backToChat() }) }
            else { this.history() }
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }
}
