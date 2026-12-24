import { window } from '@kit.ArkUI';
import { PermissionPanel } from './PermissionPanel';
import { ViewTabs } from './WorkbenchViews';
import { jobRole, RoleBinding } from './Jobs';
import { McpEndpoint, ToolSpec } from '@codelably/harness';
import { IBestGuide, IBestGuideController, IBestGuideItemType, IBestButton, IBestField, IBestFieldValueType, IBestIcon, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { Endpoint, LLM, ModelConfig, Protocol, RequestSignal } from '@codelably/harness-llm';
import { HarnessIconButton } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { LocalDemo } from './Workflow';

const GUIDE_TITLES: string[] = ['选择模型服务', '填写连接参数', '决定是否保存'];
const GUIDE_TEXT: string[] = [
  '选择提供 API Key 的服务商。使用自己的网关时，选「自定义」，再填写协议和 HTTPS 地址。',
  '填入 API Key 和模型 ID。模型 ID 要与服务商提供的名称一致，也可以通过「获取模型」选择。',
  '默认仅本次使用。开启后，密钥保存在本机。核对参数后点「使用此模型并新建会话」，测试连接是可选的。'
];

// The wrapped builder's numeric arguments are snapshots when IBestGuide reuses
// its popup. Keep navigation and content on the same observable controller.
@ObservedV2
class SetupGuide extends IBestGuideController {
  @Trace current: number = 1;
  @Trace showing: boolean = false;

  dismiss(): void {
    this.showing = false;
    this.close();
  }
}

@ComponentV2
struct ModelTipCard {
  @Require @Param guide: SetupGuide;

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text(GUIDE_TITLES[this.guide.current - 1]).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(this.guide.current + ' / ' + GUIDE_TEXT.length).fontSize(12).fontColor($r('app.color.wb_muted'))
      }.width('100%')
      Text(GUIDE_TEXT[this.guide.current - 1]).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted')).width('100%')
      Row({ space: 10 }) {
        Text('跳过').fontSize(14).height(40).fontColor($r('app.color.wb_muted')).focusable(true).onClick(() => this.guide.dismiss())
        Blank()
        if (this.guide.current > 1) {
          IBestButton({ text: '上一步', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            color: $r('app.color.wb_accent'), onBtnClick: () => { this.guide.current--; this.guide.prev(); } })
        }
        IBestButton({ text: this.guide.current === GUIDE_TEXT.length ? '开始配置' : '下一步', buttonSize: 'small', btnBorderRadius: 8,
          color: $r('app.color.wb_action'), onBtnClick: () => {
            if (this.guide.current === GUIDE_TEXT.length) this.guide.dismiss();
            else { this.guide.current++; this.guide.next(); }
          } })
      }.width('100%')
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }
}

@Builder
function modelTip(step: number, total: number, guide: IBestGuideController) {
  ModelTipCard({ guide: guide as SetupGuide })
}

@ComponentV2
export struct ModelSettings {
  @Require @Param desk: Workspace;
  @Param openPermissions: boolean = false;
  @Param onboarding: boolean = false;
  @Local private guide: SetupGuide = new SetupGuide();
  @Local private steps: IBestGuideItemType[] = [];
  private guideTimer: number = -1;
  @Local private frame: string = '';
  @Local private titleInset: number = 0;
  @Local private tipWidth: number = 286;
  private offered: boolean = false;
  private viewport: string = '';
  private guideId: string = 'hc-model-' + Date.now().toString() + '-';

  private resize(width: number, height: number): void {
    if (width < 1 || height < 1) return;
    this.viewport = Math.round(width) + '/' + Math.round(height);
    this.tipWidth = Math.min(286, Math.max(190, width - 32));
    if (this.desk.modelReadFailed || this.busy || this.secret) return;
    if (!this.offered || (this.guide.showing && this.frame !== this.viewport)) this.offerGuide();
  }

  private offerGuide(): void {
    if (!this.onboarding || this.busy || this.secret || !this.viewport) return;
    this.offered = true;
    clearTimeout(this.guideTimer);
    if (this.guide.showing) this.guide.dismiss();
    this.bodyScroll.scrollEdge(Edge.Top);
    // IBestGuide measures in window coordinates. On 2-in-1 devices the app's
    // content starts below the native title bar, which the canvas excludes.
    try {
      const name = this.getUIContext().getWindowName();
      const win = name ? window.findWindow(name) : undefined;
      this.titleInset = win && win.getWindowDecorVisible() ? win.getWindowDecorHeight() : 0;
    } catch (e) { this.titleInset = 0; }
    this.frame = this.viewport;
    this.guide = new SetupGuide();
    this.steps = [
      { componentId: this.guideId + 'provider', content: wrapBuilder(modelTip), placement: Placement.Bottom },
      { componentId: this.guideId + 'params', content: wrapBuilder(modelTip), placement: Placement.Bottom },
      { componentId: this.guideId + 'save', content: wrapBuilder(modelTip), placement: Placement.Top }
    ];
    this.guide.showing = true;
    this.guideTimer = setTimeout(() => {
      if (!this.desk.needsModel || this.busy || this.secret || !this.guide.showing) { this.guide.dismiss(); return; }
      try { this.guide.start(); } catch (e) { this.guide.dismiss(); }
    }, 180);
  }
  @Param roleIndex: number = -1;
  @Param remote: McpEndpoint | undefined = undefined;
  @Event exitPage: () => void = () => {};
  @Local provider: string = 'deepseek';
  @Local root: string = 'https://api.deepseek.com';
  @Local protocol: Protocol = 'openai-completions';
  @Local model: string = 'deepseek-flash';
  @Local remember: boolean = false;
  @Local secret: string = '';
  @Local status: string = '';
  @Local busy: boolean = false;
  @Local catalog: string[] = [];
  @Local supported: boolean = true;
  private pending?: RequestSignal;
  private presets: Endpoint[] = LLM.presets();
  private protocols: Protocol[] = ['openai-completions', 'openai-responses', 'anthropic-messages', 'google-generative-ai'];

  aboutToAppear(): void {
    if (this.openPermissions) this.section = 1;
    const profile = this.desk.roleProfiles.find((m: RoleBinding) => m.index === this.roleIndex);
    if (!profile) return;
    this.provider = profile.provider;
    this.protocol = profile.protocol;
    this.model = profile.label;
    this.root = profile.endpoint;
    this.supported = profile.tools;
  }

  aboutToDisappear(): void {
    clearTimeout(this.guideTimer);
    if (this.guide.showing) this.guide.dismiss();
    this.pending?.cancel();
    this.secret = '';
  }

  private async clearRole(index: number): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await this.desk.configureRole(index);
      this.status = '已删除对应角色的本机模型和密钥。';
    } catch (err) {
      this.status = '无法删除当前角色配置，请在会审结束后重试。';
    } finally { this.busy = false; }
  }

  private roleLabel(): string {
    const profile = this.desk.roleProfiles.find((m: RoleBinding) => m.index === this.roleIndex);
    return profile ? profile.label + ' · ' + profile.endpoint : '尚未保存独立模型';
  }

  private choose(provider: string, root: string, protocol: Protocol): void {
    if (this.busy) return;
    this.secret = '';
    this.catalog = [];
    this.status = '';
    this.provider = provider;
    this.root = root;
    this.protocol = protocol;
    this.model = provider === 'deepseek' ? 'deepseek-flash' : '';
  }

  private async apply(action: string): Promise<void> {
    if (this.busy || (!this.desk.ready && !(this.onboarding && this.desk.needsModel))) return;
    this.busy = true;
    const signal = new RequestSignal();
    this.pending = signal;
    try {
      if (action === 'forget') {
        if (this.roleIndex >= 0) await this.desk.configureRole(this.roleIndex);
        else await this.desk.forgetModel();
        this.secret = '';
        this.exitPage();
        return;
      }
      if (action === 'restore') {
        if (!await this.desk.restoreModel()) this.status = '仍无法读取本机配置，请检查设备解锁状态。';
        return;
      }
      if (action === 'local' && this.desk.enableDemo) {
        await this.desk.connect(new LocalDemo(), '本地演示', this.desk.toolEnabled);
        this.exitPage();
        return;
      }
      const token = this.secret.trim();
      if (!token) { this.status = '请先输入当前服务的密钥。'; return; }
      const config: ModelConfig = { provider: this.provider, model: this.model.trim(), baseURL: this.root.trim(),
        protocol: this.protocol, credential: async (): Promise<string> => token, capabilities: { toolCalling: this.supported } };
      if (action === 'list') {
        const list = await LLM.discover(config, signal);
        if (!signal.isCancelled()) {
          this.catalog = list;
          this.status = list.length ? '可左右滚动选择模型' : '服务没有返回模型，请手动填写。';
        }
      } else if (action === 'check') {
        await LLM.create(config).testConnection(signal);
        this.status = '连接成功，模型已返回文本。';
      } else {
        const client = LLM.create(config);
        if (this.roleIndex >= 0) {
          await this.desk.configureRole(this.roleIndex, { provider: this.provider, model: config.model,
            baseURL: client.baseURL, protocol: this.protocol, tools: this.supported }, token);
        } else await this.desk.useModel({ provider: this.provider, model: config.model, baseURL: client.baseURL,
          protocol: this.protocol, tools: this.supported }, token, this.remember);
        this.secret = '';
        if (!this.onboarding) this.exitPage();
      }
    } catch (err) {
      this.status = action === 'forget' ? '无法确认删除，请重试。' : action === 'apply' && this.remember ?
        '无法应用本机配置。请检查设备解锁状态和凭据长度。' : '请检查服务地址、模型、凭据和网络。无法获取列表时可手动填写。';
    } finally {
      this.busy = false;
    }
  }

  private async feature(remote: boolean): Promise<void> {
    if (this.busy || !this.desk.ready) return;
    this.busy = true;
    try {
      if (!remote) await this.desk.planEnabled(!this.desk.planning);
      else if (this.desk.remoteUrl) await this.desk.disconnectRemote();
      else if (this.remote) await this.desk.connectRemote(this.remote);
      this.status = '';
    } catch (err) { this.status = '无法启用，请检查模型、远程服务和可用工具。'; }
    finally { this.busy = false; }
  }

  @Builder
  chip(text: string, selected: boolean, action: () => void) {
    Text(text).fontSize(14).fontColor(selected ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
      .backgroundColor(selected ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
      .padding({ left: 14, right: 14, top: 10, bottom: 10 }).borderRadius(9).onClick(action)
  }

  @Builder
  hint(text: string) {
    Text(text).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%')
  }

  private demo(context: boolean): void {
    if (this.desk.prepareDemo(context)) this.exitPage();
    else this.getUIContext().getPromptAction().showToast({ message: '请在本地演示中使用无草稿、无目标的普通会话' });
  }

  @Builder
  protection(label: string, note: string, retry: boolean) {
    Row({ space: 14 }) {
      Column({ space: 5 }) {
        Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        this.hint(note)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      IBestSwitch({ value: retry ? this.desk.retryRequests : this.desk.recoverContext, switchSize: 21,
        activeColor: $r('app.color.wb_action'), disabled: !this.desk.ready || this.desk.chat.running,
        onChange: () => {
          this.desk.changeProtection(retry ? !this.desk.retryRequests : this.desk.retryRequests,
            retry ? this.desk.recoverContext : !this.desk.recoverContext);
        } })
    }.width('100%').padding(16).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
  }

  @Builder
  safeguards() {
    Text('模型请求').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    this.protection('临时故障自动重试', '限流或服务暂不可用时，等待 2 秒、4 秒再试。每轮最多两次，可随时停止。', true)
    this.protection('上下文超限恢复', '模型明确提示超限后，临时省略较早的一半对话再试一次。保留当前问题和工具结果。', false)
    this.hint('只影响当前工作台之后发起的对话，重启恢复默认。额外请求可能计费。已输出正文或附带图片时不自动重发。')
    Divider().color($r('app.color.wb_border'))
    Text('工具执行').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    this.hint('单次执行最多等待 120 秒，不含审批。连续 3 次相同调用没有进展时提醒模型。超时不会自动重做工具操作。')
    if (this.desk.enableDemo && !this.desk.destination) {
      Divider().color($r('app.color.wb_border'))
      Text('本地演示').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      this.hint('选择场景后手动发送。先体验请求重试，再在同一会话中体验上下文超限。')
      Row({ space: 10 }) {
        IBestButton({ text: '请求重试', plain: true, color: $r('app.color.wb_accent'), btnBorderRadius: 8,
          btnWidth: '100%', onBtnClick: () => this.demo(false) }).layoutWeight(1)
        IBestButton({ text: '上下文超限', plain: true, color: $r('app.color.wb_accent'), btnBorderRadius: 8,
          btnWidth: '100%', onBtnClick: () => this.demo(true) }).layoutWeight(1)
      }.width('100%')
    }
  }

  @Local private section: number = 0;
  private bodyScroll: Scroller = new Scroller();

  build() {
    if (this.onboarding) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.form()
        if (this.guide.showing) {
          ForEach([this.frame], (frame: string) => {
            Column() {
              IBestGuide({ controller: this.guide, data: this.steps, strictMode: false,
                popupWidth: this.tipWidth, popupCornerRadius: 16, bgColor: $r('app.color.wb_bg') }) {
                Column().width('100%').height('100%').hitTestBehavior(HitTestMode.Block)
              }
            }.width('100%').height('calc(100% + ' + this.titleInset + 'vp)').offset({ y: -this.titleInset })
          }, (frame: string) => frame)
        }
      }.width('100%').height('100%').clip(true)
        .onAreaChange((_: Area, area: Area) => { this.resize(Number(area.width), Number(area.height)); })
    } else { this.form() }
  }

  @Builder
  form() {
    Column() {
      Row({ space: 6 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回对话', action: () => this.exitPage() })
        Text(this.onboarding ? '配置模型' : this.roleIndex < 0 ? '模型与工具' : jobRole(['analyst', 'reviewer', 'editor'][this.roleIndex]) + '模型').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (this.onboarding && !this.secret && !this.desk.modelReadFailed) {
          Text('查看引导').height(44).fontSize(14).fontColor($r('app.color.wb_accent')).padding({ right: 16 }).focusable(true)
            .onClick(() => this.offerGuide())
        }
      }.width('100%').constraintSize({ maxWidth: 620 }).height(58).border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.roleIndex < 0 && !this.onboarding) {
        ViewTabs({ labels: ['模型服务', '工具授权', '运行保护'], active: this.section, selectTab: (i: number) => {
          if (!this.busy) { this.section = i; this.bodyScroll.scrollEdge(Edge.Top); }
        } }).padding({ left: 16, right: 16 })
      }
      Scroll(this.bodyScroll) {
        Column({ space: 14 }) {
          if (this.roleIndex < 0 && this.section === 2) {
            this.safeguards()
          } else if (this.roleIndex < 0 && this.section === 1) {
            PermissionPanel({ desk: this.desk }).enabled(!this.busy)
            Divider().color($r('app.color.wb_border'))
            Text('可用工具').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
            Row({ space: 12 }) {
              IBestIcon({ name: 'todo-list-o', iconSize: 22, color: $r('app.color.wb_accent') })
              Column({ space: 4 }) {
                Text('会议助手').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
                this.hint('提取待办，每次写入前需你确认')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              IBestSwitch({ value: this.desk.toolEnabled, switchSize: 21, activeColor: $r('app.color.wb_action'),
                disabled: !this.desk.ready || !this.desk.toolsSupported || this.busy, onChange: () => { this.desk.toggleTool(!this.desk.toolEnabled); } })
            }.padding(16).width('100%').backgroundColor($r('app.color.wb_soft')).borderRadius(9)
            if (this.desk.destination && this.desk.toolsSupported) {
              Row({ space: 12 }) {
                Column({ space: 4 }) {
                  Text('多步计划').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
                  this.hint('允许模型列出行动步骤、向你追问。回答会发给当前模型，写入和外发仍需逐次确认。')
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                IBestSwitch({ value: this.desk.planning, switchSize: 21, activeColor: $r('app.color.wb_action'),
                  disabled: !this.desk.ready || this.busy, onChange: () => { this.feature(false); } })
              }.padding(16).width('100%').backgroundColor($r('app.color.wb_soft')).borderRadius(9)
              if (this.remote && this.remote.modelTools?.length) {
                this.hint('远程 MCP · ' + this.remote.url)
                this.hint((this.remote.credential ? '连接时发送服务凭据，允许模型选择 ' : '匿名连接，仅使用公开查询。允许模型选择 ') +
                  (this.remote.modelTools ?? []).map((s: ToolSpec) => s.name).join('、') +
                  '。工具描述将发送给模型。离开前台或切换模型后断开。')
                IBestButton({ text: this.desk.remoteUrl ? '断开远程工具' : '连接并允许模型建议调用',
                  disabled: this.busy || !this.desk.ready, plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
                  btnWidth: '100%', onBtnClick: () => { this.feature(true); } })
              }
            }
            if (this.status) { this.hint(this.status) }
          } else {
            if (this.onboarding) {
              if (this.desk.modelReadFailed) {
                this.hint(this.desk.vaultNotice)
                IBestButton({ text: '重新读取本机配置', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
                  disabled: this.busy, onBtnClick: () => { this.apply('restore'); } })
              }
            } else if (this.roleIndex < 0) {
              this.hint('当前模型 · ' + this.desk.chat.model)
              ForEach(this.desk.roleProfiles, (profile: RoleBinding) => {
                Row({ space: 8 }) {
                  Text(jobRole(['analyst', 'reviewer', 'editor'][profile.index]) + ' · ' + profile.label + '\n' + profile.endpoint)
                    .fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1)
                  IBestButton({ text: '删除角色配置', btnBorderRadius: 8, plain: true, buttonSize: 'small',
                    disabled: this.busy, onBtnClick: () => this.clearRole(profile.index) })
                }.width('100%')
              })
              if (this.desk.destination) { this.hint(this.desk.destination) }
              if (this.desk.vaultNotice) { this.hint(this.desk.vaultNotice) }
              if (this.desk.savedModel || this.desk.vaultNotice) {
                Row({ space: 12 }) {
                  Text('本机配置 · ' + (this.desk.savedModel || '暂不可读')).layoutWeight(1).fontSize(14).fontColor($r('app.color.wb_text'))
                  IBestButton({ text: '删除并断开', buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_danger'),
                    disabled: this.busy, onBtnClick: () => { this.apply('forget'); } })
                }.width('100%')
              }
              if (this.desk.enableDemo) {
                IBestButton({ text: '使用本地演示', plain: true, color: $r('app.color.wb_accent'), btnBorderRadius: 8,
                  btnWidth: '100%', disabled: this.busy, onBtnClick: () => { this.apply('local'); } })
              }
            } else {
              this.hint(this.roleLabel())
              this.hint('角色模型独立保存在本机，密钥与主会话分开。仅用于明确选用它的会审，不会自动发送请求。')
              IBestButton({ text: '删除角色配置', plain: true, buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_danger'),
                disabled: this.busy, onBtnClick: () => this.apply('forget') })
            }
            Text('连接模型服务').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).margin({ top: 8 })
            Scroll() {
              Row({ space: 7 }) {
                this.chip('自定义', this.provider === 'custom', () => this.choose('custom', '', 'openai-completions'))
                ForEach(this.presets, (p: Endpoint) => {
                  this.chip(p.provider, this.provider === p.provider, () => this.choose(p.provider, p.baseURL, p.protocol))
                })
              }
            }.scrollBar(BarState.Off).scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
            .id(this.guideId + 'provider')
            if (this.provider === 'custom') {
              Scroll() {
                Row({ space: 7 }) {
                  ForEach(this.protocols, (p: Protocol) => {
                    this.chip(p, this.protocol === p, () => this.choose('custom', '', p))
                  })
                }
              }.scrollBar(BarState.Off).scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
              IBestField({ showLabel: false, value: this.root, placeholder: 'HTTPS API 根地址', disabled: this.busy,
                onChange: (v: IBestFieldValueType) => {
                  this.root = v.toString(); this.secret = ''; this.catalog = [];
                } })
            } else {
              this.hint(this.protocol + '\n' + this.root)
            }
            Column({ space: 12 }) {
              IBestField({ showLabel: false, value: this.secret, type: 'password', placeholder: 'API Key', disabled: this.busy,
                onChange: (v: IBestFieldValueType) => { this.secret = v.toString(); } })
              IBestField({ showLabel: false, value: this.model, placeholder: '模型 ID', disabled: this.busy,
                onChange: (v: IBestFieldValueType) => { this.model = v.toString(); } })
            }.width('100%').id(this.guideId + 'params')
            if (this.catalog.length) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.catalog, (name: string) => {
                    this.chip(name, name === this.model, () => { this.model = name; })
                  })
                }
              }.scrollBar(BarState.Off).scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
            }
            Row() {
              Text('模型支持工具调用').fontColor($r('app.color.wb_text')).fontSize(15)
              Blank()
              IBestSwitch({ value: this.supported, switchSize: 21, activeColor: $r('app.color.wb_action'),
                disabled: this.busy, onChange: () => { this.supported = !this.supported; } })
            }.width('100%')
            if (this.roleIndex < 0) {
              Row() {
                Text('在本机记住模型和密钥').fontColor($r('app.color.wb_text')).fontSize(15)
                Blank()
                IBestSwitch({ value: this.remember, switchSize: 21, activeColor: $r('app.color.wb_action'),
                  disabled: this.busy, onChange: () => { this.remember = !this.remember; } })
              }.width('100%').id(this.guideId + 'save')
              this.hint(this.remember ? '使用模型时覆盖当前工作区的本机配置。解锁后可读取，重启恢复，不自动发请求。' :
                '仅本次使用。已有的本机配置仍在下次启动时恢复。')
              this.hint('测试连接会发送一条简短请求，可能计费。切换后进入新会话。使用在线服务时，输入、该会话的历史和工具结果会发送给所选服务。')
            } else {
              this.hint('获取列表和测试连接会访问所选服务。保存时覆盖此角色原有的本机配置，原模型不同的未完成会审需切回原配置才能恢复。')
            }
            Row({ space: 10 }) {
              IBestButton({ text: '获取模型', plain: true, btnBorderRadius: 8, btnWidth: '100%', disabled: this.busy,
                color: $r('app.color.wb_accent'), onBtnClick: () => { this.apply('list'); } }).layoutWeight(1)
              IBestButton({ text: '测试连接', plain: true, btnBorderRadius: 8, btnWidth: '100%', disabled: this.busy,
                color: $r('app.color.wb_accent'), onBtnClick: () => { this.apply('check'); } }).layoutWeight(1)
            }.width('100%')
            if (this.status) { this.hint(this.status) }
            IBestButton({ text: this.roleIndex < 0 ? '使用此模型并新建会话' : '保存角色配置', btnBorderRadius: 8, btnWidth: '100%', disabled: this.busy, loading: this.busy,
              color: $r('app.color.wb_action'), onBtnClick: () => { this.apply('apply'); } })
          }
        }.width('100%').constraintSize({ maxWidth: 620 }).alignItems(HorizontalAlign.Start)
        .padding({ left: 20, right: 20, bottom: 24, top: 12 })
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor($r('app.color.wb_bg'))
  }
}
