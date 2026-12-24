import { textDigest } from './SessionTools';
import { HarnessIconButton } from '@codelably/harness-ui';
import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { StepModel, RoleBinding, CopyGrant, delivery, linkable, JobGroup, jobRole, priorText } from './Jobs';
import { PlanLink, WorkItem, ProposedPlan } from './Planning';
import { Workspace } from './Workspace';

@ComponentV2
export struct PlanningPanel {
  @Require @Param desk: Workspace;
  @Param parentGroup: JobGroup | undefined = undefined;
  @Event back: () => void = () => {};
  @Local private proposal: ProposedPlan | undefined = undefined;
  @Local private link: PlanLink | undefined = undefined;
  @Local private picking: boolean = false;
  @Local private choosing: boolean = false;
  @Local private stepIndex: number = -1;
  @Local private stepModel: StepModel | undefined = undefined;
  @Local private grant: CopyGrant | undefined = undefined;
  @Local private material: string = '';
  @Local private goal: string = '';
  @Local private criteria: string = '';
  @Local private notice: string = '';
  @Local private calls: number = 6;
  @Local private tokens: number = 8192;
  private session: string = '';
  private route: string = '';

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.route = this.desk.scheduleRoute;
    const brief = this.parentGroup?.plan?.brief;
    this.goal = brief?.goal ?? (this.desk.destination ? this.desk.goal : '编写内测通知。文档已更新，设备测试尚未完成。');
    this.criteria = brief?.conditions.join('\n') ?? (this.desk.destination ? '' : '说明设备测试进度\n提供回退方案');
  }

  aboutToDisappear(): void {
    this.desk.discardPlan();
  }

  private async generate(): Promise<void> {
    this.notice = '';
    try {
      this.proposal = await this.desk.draftPlan(this.session, this.route, this.goal, this.criteria,
        this.calls, this.tokens, this.parentGroup?.operation ?? '', this.parentGroup ? priorText(this.parentGroup) : '', this.link);
    } catch (err) {
      this.notice = '未生成可执行计划，请核对输入、模型和依赖格式后重试。';
    }
  }

  private async approve(plan: ProposedPlan): Promise<void> {
    try {
      const running = this.desk.approvePlan(this.session, this.route, plan, this.grant, this.stepModel);
      if (this.desk.chat.running) this.back();
      await running;
    } catch (err) {
      this.notice = '未启动。请检查会话、模型、预算并重新生成计划。';
    }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  title(value: string) {
    Text(value).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
  }

  @Builder
  options(label: string, choices: number[], tokens: boolean) {
    Row({ space: 8 }) {
      this.hint(label)
      Blank()
      ForEach(choices, (value: number) => {
        IBestButton({ text: value.toString(), plain: value !== (tokens ? this.tokens : this.calls),
          btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'), onBtnClick: () => {
            if (tokens) this.tokens = value;
            else this.calls = value;
          } })
      })
    }.width('100%')
  }

  @Builder
  dependency() {
    if (this.desk.groups.some((group: JobGroup) => linkable(group, this.route, this.parentGroup?.operation ?? ''))) {
      Divider()
      IBestButton({ text: this.picking ? '收起可引用任务' : '引用其他任务的交付', btnBorderRadius: 8, plain: true, buttonSize: 'small',
        color: $r('app.color.wb_action'), onBtnClick: () => { this.picking = !this.picking; } })
      if (this.picking) {
        this.hint('选择同会话、同模型下已完成的任务。只发送下方选中的交付文本。')
        ForEach(this.desk.groups.filter((group: JobGroup) => linkable(group, this.route, this.parentGroup?.operation ?? '')),
          (group: JobGroup) => {
            Column({ space: 8 }) {
              this.hint(delivery(group).slice(0, 80))
              IBestButton({ text: '引用 · ' + new Date(group.created).toLocaleString(), plain: true, btnBorderRadius: 8,
                buttonSize: 'small', onBtnClick: () => {
                  this.link = { operation: group.operation, text: delivery(group) };
                  this.picking = false;
                } })
            }.padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft')).width('100%').alignItems(HorizontalAlign.Start)
          })
      }
      if (this.link) {
        this.title('随本轮请求发送')
        this.hint(this.link.text)
        IBestButton({ text: '移除引用', btnBorderRadius: 8, plain: true, buttonSize: 'small',
          onBtnClick: () => { this.link = undefined; } })
      }
    }
  }

  @Builder
  access(plan: ProposedPlan) {
    if (this.desk.filesEnabled && this.desk.names.length && plan.items.some((item: WorkItem) => item.role === 'analyst' || item.role === 'reviewer')) {
      Divider()
      IBestButton({ text: this.choosing ? '收起授权选项' : '授权读取副本', color: $r('app.color.wb_action'),
        btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => { this.choosing = !this.choosing; } })
      if (this.choosing) {
        this.hint('可选一个分析或复核步骤，授予一次 read_copy。选择步骤后再选择一个不超过 2000 字的会话副本。')
        ForEach(plan.items, (item: WorkItem, i: number) => {
          if (item.role === 'analyst' || item.role === 'reviewer') {
            IBestButton({ text: '步骤 ' + (i + 1) + ' · ' + jobRole(item.role), btnBorderRadius: 8,
              buttonSize: 'small', plain: this.stepIndex !== i, color: $r('app.color.wb_action'),
              onBtnClick: () => { this.stepIndex = i; this.grant = undefined; } })
          }
        })
        if (this.stepIndex >= 0) {
          ForEach(this.desk.names, (name: string) => {
            Text(name).fontSize(15).lineHeight(22).fontColor($r('app.color.wb_accent')).padding(10)
              .backgroundColor($r('app.color.wb_tint')).borderRadius(9).onClick(() => {
                const text = this.desk.readDocument(name);
                if (!text || text.length > 2000) {
                  this.notice = '请选择非空且不超过 2000 字的副本。';
                  this.grant = undefined;
                  return;
                }
                this.grant = { index: this.stepIndex, name, digest: textDigest(text) };
                this.material = text;
                this.choosing = false;
                this.notice = '';
              })
          })
        }
      }
      if (this.grant) {
        this.title('步骤 ' + (this.grant.index + 1) + ' 可读一次 · ' + this.grant.name)
        this.hint(this.material)
        this.hint('读取会追加一次请求。' + (this.desk.destination ? (this.stepModel?.step === this.grant.index ? '以上正文将发送给指定角色模型，' : '以上正文将发送给当前模型，') + '后续步骤可能引用其内容。' : '本地演示只在设备中处理。'))
        IBestButton({ text: '取消授权', btnBorderRadius: 8, plain: true, buttonSize: 'small',
          onBtnClick: () => { this.grant = undefined; this.material = ''; } })
      }
    }
  }

  @Builder
  form() {
    this.title('交付目标')
    if (this.desk.destination) {
      TextArea({ text: this.goal, placeholder: '描述希望得到的文本和已知事实' }).maxLength(600).height(92)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((value: string) => { this.goal = value; })
    } else { this.hint(this.goal) }
    this.title('验收条件')
    if (this.desk.destination) {
      TextArea({ text: this.criteria, placeholder: '每行一项，最多 4 项，每项 160 字' }).maxLength(644).height(104)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((value: string) => { this.criteria = value; })
    } else { this.hint(this.criteria) }
    if (this.parentGroup) {
      this.title('随本次请求发送')
      this.hint(priorText(this.parentGroup))
    }
    Divider()
    this.dependency()
    this.title('本轮预算')
    this.options('最多请求', [6, 8], false)
    this.options('Token', [4096, 8192, 16384], true)
    this.hint('含规划、执行、重试和验收。按模型上报用量决定是否启动下一批，实际用量可能超出。每次重新生成单独计费。')
    this.hint(this.desk.destination ? '先向 ' + this.desk.chat.model + '（' + this.desk.destination +
      '）发送以上内容生成计划。审批后才执行，默认不授予工具。' : '固定离线演示，使用预设回复，不联网、不计费。')
    IBestButton({ text: '生成计划', btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: !this.goal.trim() || !this.criteria.trim(), onBtnClick: () => { this.generate(); } })
  }

  @Builder
  preview(plan: ProposedPlan) {
    this.title('待批准 · ' + plan.items.length + ' 步 + 逐项验收')
    this.hint(plan.brief.goal)
    this.hint(plan.brief.conditions.join(' · '))
    ForEach(plan.items, (item: WorkItem, i: number) => {
      Column({ space: 6 }) {
        this.title((i + 1) + '  ' + jobRole(item.role) + '   ·   ' + (item.dependsOn.length ?
          '依赖 ' + item.dependsOn.map((n: number) => n + 1).join('、') : '独立执行'))
        this.hint(item.task)
        if (this.desk.destination && this.desk.roleProfiles.length) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.desk.roleProfiles, (model: RoleBinding) => {
              IBestButton({ text: model.label, buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_accent'),
                plain: this.stepModel?.step !== i || this.stepModel?.role.index !== model.index,
                onBtnClick: () => {
                  this.stepModel = this.stepModel?.step === i && this.stepModel.role.index === model.index ?
                    undefined : { step: i, role: model };
                } }).margin({ right: 6, top: 6 })
            })
          }
        }
      }.width('100%').padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft')).alignItems(HorizontalAlign.Start)
    })
    if (this.desk.destination && this.desk.roleProfiles.length) {
      this.hint('可为一个步骤指定角色模型，再次点按取消。只发送规划目标、条件、显式引文、步骤要求与依赖结果。其他步骤使用当前模型。')
      if (this.stepModel) {
        this.hint('步骤 ' + (this.stepModel.step + 1) + ' · ' + this.stepModel.role.label + ' · ' + this.stepModel.role.endpoint)
      }
    }
    this.access(plan)
    this.hint('已请求 1 / ' + plan.brief.maxCalls + ' 次 · 已上报 ' + plan.planningTokens + ' / ' +
      plan.brief.tokenLimit + ' Token。批准后按依赖执行，验收员将逐项引用终稿。计划 5 分钟内有效。')
    if (this.grant && plan.items.length + 3 > plan.brief.maxCalls) {
      this.hint('授权读取需要多一次请求。请取消授权或返回调整为 8 次。')
    }
    if (plan.planningTokens >= plan.brief.tokenLimit) {
      this.hint('生成计划已用完预算，请返回调整。')
    }
    Row({ space: 12 }) {
      IBestButton({ text: '返回调整', btnBorderRadius: 8, plain: true, onBtnClick: () => {
        this.desk.discardPlan();
        this.grant = undefined;
        this.material = '';
        this.stepIndex = -1;
        this.stepModel = undefined;
        this.choosing = false;
        this.proposal = undefined;
        this.notice = '';
      } })
      IBestButton({ text: '批准并执行', btnBorderRadius: 8, color: $r('app.color.wb_action'),
        disabled: plan.planningTokens >= plan.brief.tokenLimit || (!!this.grant && plan.items.length + 3 > plan.brief.maxCalls), onBtnClick: () => { this.approve(plan); } })
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回任务进度', action: () => this.back() })
        Text(this.parentGroup ? '根据反馈重排' : '动态规划').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.notice) { this.hint(this.notice) }
      Scroll() {
        Column({ space: 14 }) {
          if (this.desk.chat.running) {
            this.hint('正在生成计划，返回可取消本次请求。')
          } else if (this.proposal) { this.preview(this.proposal) }
          else { this.form() }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 28 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
