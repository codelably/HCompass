import { pasteboard } from '@kit.BasicServicesKit';
import { AgentPanel } from './AgentPanel';
import { ModelSettings } from './ModelSettings';
import { ViewTabs } from './WorkbenchViews';
import { IBestButton, IBestTag, IBestField, IBestFieldValueType, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ExtensionCheck, checkNative, extensionReport, PluginRow, RegistrySource, McpEndpoint } from '@codelably/harness';
import { Workspace } from './Workspace';
import { StationProject } from './ProjectStation';
import { ProjectStationPanel } from './ProjectStationPanel';
import { RemotePanel } from './RemotePanel';

@ComponentV2
export struct PluginPanel {
  @Require @Param desk: Workspace;
  @Param projects: StationProject[] = [];
  @Param diagnostics: boolean = false;
  @Local private projectPage: boolean = this.diagnostics;
  @Param registry: RegistrySource | undefined = undefined;
  @Param remote: McpEndpoint | undefined = undefined;
  @Event closePage: () => void = () => {};
  @Local private query: string = '';
  @Local private installed: boolean = false;
  @Local private remotePage: boolean = false;

  @Param endpoints: McpEndpoint[] = [];
  @Param requiredNative: string[] = [];
  @Event bindBack: (callback: () => boolean) => void = () => {};
  @Local private inspecting: boolean = false;
  @Local private repair: string = '';
  @Local private checked: string = '';
  @Local private feedback: string = '';

  aboutToAppear(): void {
    this.bindBack(() => this.back());
    this.inspect();
  }

  aboutToDisappear(): void { this.bindBack(() => false); }

  private back(): boolean {
    if (this.repair) this.repair = '';
    else if (this.projectPage && !this.diagnostics) this.projectPage = false;
    else if (this.remotePage) this.remotePage = false;
    else if (this.inspecting) this.inspecting = false;
    else this.closePage();
    this.inspect();
    return true;
  }

  private inspect(): void {
    this.desk.recheckPlugins();
    this.checked = new Date().toTimeString().slice(0, 8);
    this.feedback = '';
  }

  private natives(): string[] {
    return Array.from(new Set<string>(this.requiredNative.concat(this.desk.mountedNative)));
  }

  private async copyReport(): Promise<void> {
    this.inspect();
    const checks = this.desk.plugins.map((row: PluginRow) => this.desk.pluginState(row))
      .concat(this.natives().map((id: string) => checkNative(id, this.desk.mountedNative)))
      .concat(this.endpoints.map((e: McpEndpoint) => this.desk.serviceState(e.url)))
      .concat(this.projects.map((p: StationProject) => this.desk.stationState(p)));
    const text = extensionReport(this.desk.revision, checks, this.projects.length);
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      this.feedback = '已复制检查时间、目录版本、项目数和各状态数量。';
    } catch (e) { this.feedback = '复制失败，请稍后重试。'; }
  }

  private fix(action: string): void {
    if (action === 'reload') this.inspect();
    else if (action === 'registry') this.desk.refreshPlugins();
    else if (action === 'projects') this.projectPage = true;
    else this.repair = action;
  }

  @Builder
  fixButton(action: string) {
    if (['permissions', 'model', 'services', 'presets', 'projects', 'reload'].includes(action) || (action === 'registry' && this.registry)) {
      IBestButton({ text: action === 'permissions' ? '去授权' : action === 'model' ? '模型设置' :
        action === 'projects' ? '查看项目' : action === 'presets' ? '查看预设' :
        action === 'services' ? '管理服务' : action === 'reload' ? '重新检查' : '刷新目录',
        buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
        disabled: !this.desk.ready || this.desk.chat.running, onBtnClick: () => this.fix(action) })
    }
  }

  @Builder
  result(title: string, check: ExtensionCheck, id: string = '') {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(title).layoutWeight(1).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        IBestTag({ text: check.status, color: check.available ? $r('app.color.wb_tint') : $r('app.color.wb_soft'),
          textColor: check.available ? $r('app.color.wb_accent') : $r('app.color.wb_text') })
      }.width('100%')
      Text(check.location + ' · ' + check.detail).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted'))
      if (check.action) {
        Row({ space: 10 }) {
          this.fixButton(check.action)
          if (id) {
            IBestButton({ text: '查看详情', plain: true, buttonSize: 'small', btnBorderRadius: 8,
              color: $r('app.color.wb_accent'), onBtnClick: () => {
                this.query = id;
                this.installed = false;
                this.inspecting = false;
              } })
          }
        }.width('100%')
      }
    }.width('100%').padding(15).alignItems(HorizontalAlign.Start).borderRadius(12)
      .border({ width: 1, color: $r('app.color.wb_border') })
  }

  @Builder
  checks() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('本机检查 · ' + this.checked).layoutWeight(1).fontSize(14).fontColor($r('app.color.wb_text'))
        IBestButton({ text: '重新检查', buttonSize: 'small', plain: true, btnBorderRadius: 8,
          disabled: this.desk.chat.running, color: $r('app.color.wb_accent'), onBtnClick: () => this.inspect() })
        IBestButton({ text: '复制摘要', buttonSize: 'small', plain: true, btnBorderRadius: 8,
          disabled: this.desk.chat.running, color: $r('app.color.wb_accent'), onBtnClick: () => { this.copyReport(); } })
      }.width('100%')
      Text(this.feedback || '仅读取本机状态。不会连接服务、请求模型或执行命令。')
        .fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
      if (this.desk.pluginNotice) {
        Text(this.desk.pluginNotice).fontSize(13).fontColor($r('app.color.wb_muted'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    List({ space: 12 }) {
      ForEach(this.desk.plugins, (row: PluginRow) => {
        ListItem() { this.result(row.bundle.title + ' · ' + row.bundle.version, this.desk.pluginState(row), row.bundle.id) }
      }, (row: PluginRow) => JSON.stringify([row, this.desk.pluginState(row)]))
      ForEach(this.natives(), (id: string) => {
        ListItem() { this.result(id, checkNative(id, this.desk.mountedNative)) }
      }, (id: string) => id + this.desk.mountedNative.includes(id))
      ForEach(this.endpoints, (endpoint: McpEndpoint) => {
        ListItem() { this.result(endpoint.url.split('/')[2] || 'MCP', this.desk.serviceState(endpoint.url)) }
      }, (endpoint: McpEndpoint) => endpoint.url + this.desk.serviceState(endpoint.url).status)
      ForEach(this.projects, (project: StationProject) => {
        ListItem() { this.result(project.title, this.desk.stationState(project)) }
      }, (project: StationProject) => project.id + project.url + this.desk.stationState(project).status)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  action(row: PluginRow, title: string, command: string, primary: boolean) {
    IBestButton({ text: title, btnBorderRadius: 8, buttonSize: 'small', plain: !primary, disabled: !this.desk.ready,
      color: primary ? $r('app.color.wb_action') : $r('app.color.wb_accent'),
      onBtnClick: () => {
        if (this.desk.changePlugin(row.bundle.id, command) && command === 'use') this.closePage();
      } })
  }

  @Builder
  card(row: PluginRow) {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Row() {
          IBestIcon({ name: row.bundle.kind === 'skill' ? 'notes-o' : 'todo-list-o',
            iconSize: 23, color: $r('app.color.wb_accent') })
        }.width(44).height(44).borderRadius(9).backgroundColor($r('app.color.wb_tint')).justifyContent(FlexAlign.Center)
        Column({ space: 4 }) {
          Text(row.bundle.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          Text((row.bundle.kind === 'skill' ? 'Skill' : 'Workflow') + '  ·  ' + row.bundle.version)
            .fontSize(12).fontColor($r('app.color.wb_muted'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(this.desk.pluginState(row).status)
          .fontSize(12).fontColor(row.blocked ? $r('app.color.wb_danger') : $r('app.color.wb_accent'))
      }.width('100%')
      Text(row.bundle.summary).fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text'))
      Text(row.bundle.kind === 'skill' ? this.desk.pluginState(row).location + ' · ' + row.bundle.prompt :
        '仅本机处理 · ' + row.bundle.steps.join(' → ') + ' · 每次保存需确认')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
      Row({ space: 8 }) {
        if (row.installed) { this.action(row, '卸载', 'remove', false) }
        Blank()
        if (row.enabled) { this.action(row, '停用', 'disable', false) }
        this.fixButton(this.desk.pluginState(row).action)
        if (['use', 'enable', 'install'].includes(this.desk.pluginState(row).action)) {
          if (!row.installed || row.update) {
            this.action(row, row.update ? '更新' : '安装', 'install', true)
          } else if (!row.enabled) {
            this.action(row, '启用', 'enable', true)
          } else { this.action(row, '使用', 'use', true) }
        }
      }.width('100%').margin({ top: 3 })
    }.padding(16).width('100%').borderRadius(9).alignItems(HorizontalAlign.Start)
      .border({ width: 1, color: $r('app.color.wb_border') })
  }

  private results(): PluginRow[] {
    return this.desk.plugins.filter((r: PluginRow) => (!this.installed || r.installed) &&
      (r.bundle.title + r.bundle.id + r.bundle.summary).includes(this.query.trim()));
  }

  build() {
    if (this.repair === 'services' || this.repair === 'presets') {
      AgentPanel({ desk: this.desk, endpoints: this.endpoints, initialTab: this.repair === 'services' ? '服务' : '预设',
        pluginsPage: () => { this.back(); }, closePage: () => { this.back(); } })
    } else if (this.repair) {
      ModelSettings({ desk: this.desk, openPermissions: this.repair === 'permissions', remote: this.remote,
        exitPage: () => { this.back(); } })
    } else {
      this.panel()
    }
  }

  @Builder
  panel() {
    Column({ space: 12 }) {
      Row({ space: 6 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => { this.back(); } })
        Text(this.projectPage ? '项目工作站' : this.remotePage ? '远程工具' : this.inspecting ? '运行检查' : '扩展管理')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (!this.inspecting && !this.remotePage && !this.projectPage) {
          IBestButton({ text: '运行检查', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            color: $r('app.color.wb_accent'), onBtnClick: () => { this.inspect(); this.inspecting = true; } })
        }
        if (this.remote && !this.remotePage && !this.projectPage && !this.inspecting) {
          IBestButton({ text: '远程 MCP', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            color: $r('app.color.wb_accent'), onBtnClick: () => { this.remotePage = true; } })
        }
      }.height(54).width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.projectPage && this.projects.length) {
        ProjectStationPanel({ diagnostics: this.diagnostics, session: this.desk.chat.session, desk: this.desk, projects: this.projects, backToChat: () => this.closePage() })
      } else if (this.remotePage && this.remote) {
        RemotePanel({ session: this.desk.chat.session, endpoint: this.remote, desk: this.desk })
      } else if (this.inspecting) {
        this.checks()
      } else {
        if (this.projects.length) {
          Row({ space: 10 }) {
            IBestIcon({ name: 'todo-list-o', iconSize: 20, color: $r('app.color.wb_accent') })
            Text('项目工作站').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
            Text(this.projects.length + ' 个项目').fontSize(13).fontColor($r('app.color.wb_muted'))
            IBestIcon({ name: 'arrow', iconSize: 16, color: $r('app.color.wb_muted') })
          }.width('100%').padding(14).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
            .focusable(true).accessibilityGroup(true).onClick(() => { this.projectPage = true; })
        }
        IBestField({ showLabel: false, value: this.query, leftIcon: 'search', placeholder: '搜索技能或工作流',
          clearable: true, hasBorder: false, onChange: (v: IBestFieldValueType) => { this.query = v.toString(); } })
          .borderRadius(9).clip(true)
        Row({ space: 10 }) {
          ViewTabs({ labels: ['全部', '已安装'], active: this.installed ? 1 : 0,
            selectTab: (i: number) => { this.installed = i === 1; } }).layoutWeight(1)
          Text('目录 v' + this.desk.revision).fontSize(13).fontColor($r('app.color.wb_muted'))
          if (this.registry) {
            HarnessIconButton({ icon: 'replay', label: '刷新签名目录', action: () => { this.desk.refreshPlugins(); } })
          }
        }.width('100%')
        if (this.registry) {
          Text('更新来源 · ' + this.registry.url).fontSize(13).fontColor($r('app.color.wb_muted'))
        }
        if (this.desk.pluginNotice) {
          Text(this.desk.pluginNotice).fontSize(14).fontColor($r('app.color.wb_muted'))
        }
        List({ space: 14 }) {
          ForEach(this.results(), (row: PluginRow) => {
            ListItem() { this.card(row) }
          }, (row: PluginRow) => JSON.stringify(row))
          if (!this.results().length) {
            ListItem() { Text('没有符合条件的扩展').width('100%').textAlign(TextAlign.Center)
              .fontColor($r('app.color.wb_muted')).padding(32) }
          }
        }.layoutWeight(1).width('100%')
      }
    }.height('100%').width('100%').constraintSize({ maxWidth: 680 })
      .padding({ left: 16, right: 16, bottom: 16 }).alignItems(HorizontalAlign.Start)
  }
}
