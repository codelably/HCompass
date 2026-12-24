import { ModelSettings } from './ModelSettings';
import { IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { RoleBinding, Roundtable, roundTarget } from './Jobs';
import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { CopyGrant, jobRole, JobGroup, planCalls } from './Jobs';
import { textDigest } from './SessionTools';

@ComponentV2
export struct RoundForm {
  @Require @Param desk: Workspace;
  @Event back: () => void = () => {};
  @Local private goal: string = '';
  @Local private calls: number = 6;
  @Local private tokens: number = 8192;
  @Local private setting: number = -1;
  @Local private participant: number = -1;
  @Local private grants: CopyGrant[] = [];
  @Local private copies: string[] = ['', ''];
  @Local private models: RoleBinding[] = [];
  @Local private changeId: string = '';
  @Local private bind: boolean = false;
  @Local private error: string = '';
  private session: string = '';
  private route: string = '';

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.route = this.desk.scheduleRoute;
    if (this.desk.filesEnabled && !this.desk.currentRevision()?.group) {
      try { this.changeId = this.desk.currentChangeId(); } catch (err) { this.changeId = ''; }
    }
    this.goal = this.desk.destination ? this.desk.goal : '评估新版本能否开始小范围试用，明确上线条件。';
  }

  private saved(index: number): RoleBinding | undefined {
    return this.desk.roleProfiles.find((m: RoleBinding) => m.index === index);
  }

  private selected(index: number): RoleBinding | undefined {
    return this.models.find((m: RoleBinding) => m.index === index);
  }

  private reset(index: number): void {
    this.grants = this.grants.filter((g: CopyGrant) => g.index !== index);
    this.participant = -1;
    this.copies = this.copies.map((text: string, i: number) => i === index ? '' : text);
  }

  private toggle(index: number): void {
    const saved = this.saved(index);
    if (!saved) return;
    this.reset(index);
    this.models = this.selected(index) ? this.models.filter((m: RoleBinding) => m.index !== index) :
      this.models.concat([saved]);
  }

  private choose(name: string): void {
    try {
      const body = this.desk.readDocument(name);
      if (!body.trim() || body.length > 2000) throw new Error('Size');
      const index = this.participant;
      const grant: CopyGrant = { index, name, digest: textDigest(body) };
      this.reset(index);
      this.grants = this.grants.concat([grant]);
      this.copies = this.copies.map((text: string, i: number) => i === index ? body : text);
      this.error = '';
    } catch (err) { this.error = '请选择 1 至 2000 字的非空副本。'; }
  }

  private async launch(): Promise<void> {
    try {
      const options: Roundtable = { goal: this.goal, maxCalls: this.calls, tokenLimit: this.tokens, models: this.models };
      if (this.bind) options.changeId = this.changeId;
      const task = this.desk.startRound(this.session, this.route, options, this.grants[0], this.grants[1]);
      if (this.desk.chat.running) this.back();
      await task;
    } catch (err) { this.error = '无法启动，请核对会话、模型、目标和授权文件版本。'; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  options(values: number[], calls: boolean) {
    Row({ space: 10 }) {
      ForEach(values, (n: number) => {
        Text(String(n)).textAlign(TextAlign.Center).layoutWeight(1).padding(10).fontSize(15).borderRadius(9)
          .fontColor((calls ? this.calls : this.tokens) === n ? Color.White : $r('app.color.wb_text'))
          .backgroundColor((calls ? this.calls : this.tokens) === n ? $r('app.color.wb_action') : $r('app.color.wb_soft'))
          .onClick(() => { if (calls) this.calls = n; else this.tokens = n; })
      })
    }.width('100%')
  }

  @Builder
  member(role: string, detail: string, index: number) {
    Column({ space: 6 }) {
      Text(role).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
      this.hint(detail)
      if (this.desk.destination) {
        Text(this.selected(index) ? this.selected(index)?.label + ' · ' + this.selected(index)?.endpoint :
          '随主会话 · ' + this.desk.chat.model).fontSize(14).fontColor($r('app.color.wb_accent'))
        Row({ space: 8 }) {
          IBestButton({ text: '配置模型', btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => {
            this.reset(index);
            this.models = this.models.filter((m: RoleBinding) => m.index !== index);
            this.setting = index;
          } })
          if (this.saved(index)) {
            IBestButton({ text: this.selected(index) ? '随主会话' : '使用角色模型', plain: true, btnBorderRadius: 8,
              buttonSize: 'small', onBtnClick: () => this.toggle(index) })
          }
        }
      }
      if (index < 2 && this.desk.destination && this.desk.filesEnabled && this.desk.names.length &&
        (this.selected(index)?.tools ?? this.desk.toolsSupported)) {
        IBestButton({ text: this.copies[index] ? '撤销读取授权' : this.participant === index ? '收起副本' : '选择只读副本',
          btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => {
            if (this.copies[index]) this.reset(index);
            else this.participant = this.participant === index ? -1 : index;
          } })
        if (this.participant === index) {
          ForEach(this.desk.names, (name: string) => {
            Text(name).fontSize(15).fontColor($r('app.color.wb_action')).padding(8).onClick(() => this.choose(name))
          })
        }
        if (this.copies[index]) {
          Text('允许读取一次 · ' + this.grants.find((g: CopyGrant) => g.index === index)?.name + '\n' + this.copies[index])
            .fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text'))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  build() {
    if (this.setting >= 0) {
      ModelSettings({ desk: this.desk, roleIndex: this.setting, exitPage: () => { this.setting = -1; } })
    } else { this.form() }
  }

  @Builder
  form() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回任务进度', action: () => this.back() })
        Text('并行会审').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.error) { Text(this.error).fontSize(14).fontColor($r('app.color.wb_accent')) }
      Scroll() {
        Column({ space: 12 }) {
          if (this.desk.destination) {
            this.hint('主模型 · ' + this.desk.chat.model + '（' + this.desk.destination +
              '）。两个独立请求只共享目标，不带会话或记忆。两位成员各可读取一份授权副本，可能产生费用。')
            TextArea({ text: this.goal, placeholder: '希望两位成员分别评估什么？' }).height(96).maxLength(600)
              .fontSize(15).onChange((value: string) => { this.goal = value; })
          } else {
            this.hint('离线演示 · 预设回复，不联网')
            Text(this.goal).fontSize(16).lineHeight(24).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          }
          if (this.changeId) {
            Row({ space: 8 }) {
              Text('绑定变更集 · ' + this.changeId.slice(0, 12)).fontSize(15).fontWeight(FontWeight.Medium)
                .layoutWeight(1).fontColor($r('app.color.wb_text'))
              IBestSwitch({ value: this.bind, switchSize: 21, activeColor: $r('app.color.wb_action'),
                onChange: () => { this.bind = !this.bind; } })
            }.width('100%')
            this.hint('仅在本机匹配工作站回执。绑定不会发送代码或摘要。')
          }
          this.member('分析员', '提出可执行方案和验证步骤。', 0)
          this.member('复核员', '独立检查风险、依据和回退条件。', 1)
          this.member('编辑 · 等待确认', '你确认后，编辑才会收到目标和两份最新意见。', 2)
          this.hint('整组请求次数上限 · 包含读取、追问、重试和汇总')
          this.options([4, 6, 8], true)
          this.hint('已上报 Token 阈值 · 达到后停止追加，在途请求仍可能超出')
          this.options([4096, 8192, 16384], false)
          if (this.calls < this.grants.length + 3) { this.hint('两份副本加上汇总至少需 5 次请求，请增加次数。') }
          IBestButton({ text: '启动并行会审', btnBorderRadius: 8, color: $r('app.color.wb_action'),
            disabled: this.calls < this.grants.length + 3 || !this.goal.trim() || this.desk.chat.running, onBtnClick: () => this.launch() })
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 30 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}

@ComponentV2
export struct RoundActions {
  @Require @Param desk: Workspace;
  @Require @Param group: JobGroup;
  @Local private index: number = -1;
  @Local private question: string = '';
  @Local private error: string = '';

  private async send(): Promise<void> {
    try {
      await this.desk.continueRound(this.group, this.index, this.index === 2 ? '' : this.question);
    } catch (err) { this.error = '状态已变化或预算不足，请重新核对。'; }
  }

  build() {
    Column({ space: 10 }) {
      if (this.index < 0) {
        if (planCalls(this.group) + 2 <= (this.group.roundtable?.maxCalls ?? 0)) {
          Row({ space: 8 }) {
            ForEach([0, 1], (i: number) => {
              if (!this.group.steps[i].follow) {
                IBestButton({ text: '追问' + jobRole(this.group.steps[i].spec.role), btnBorderRadius: 8, plain: true,
                  buttonSize: 'small', onBtnClick: () => {
                    this.index = i; this.question = this.desk.destination ? '' : '请补充回退验证。';
                  } })
              }
            })
          }
        }
        IBestButton({ text: '交给编辑汇总', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => { this.index = 2; } })
      } else {
        Text((this.desk.destination ? roundTarget(this.group, this.index, this.desk.chat.model + ' · ' + this.desk.destination) : '本地演示') +
          (this.index === 2 ? '\n发送目标和两份最新意见，可能包含副本中的内容。' : '\n只重发该角色的目标、原意见和追问，不再读取副本。'))
          .fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted'))
        if (this.index < 2) {
          TextArea({ text: this.question, placeholder: '填写补充要求' }).height(85).maxLength(300)
            .onChange((value: string) => { this.question = value; })
        }
        Row({ space: 8 }) {
          IBestButton({ text: '取消', plain: true, btnBorderRadius: 8, onBtnClick: () => { this.index = -1; this.error = ''; } })
          IBestButton({ text: this.index === 2 ? '确认汇总' : '发送追问', color: $r('app.color.wb_action'), btnBorderRadius: 8,
            disabled: this.index < 2 && !this.question.trim(), onBtnClick: () => this.send() })
        }
      }
      if (this.error) { Text(this.error).fontSize(14).fontColor($r('app.color.wb_accent')) }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
