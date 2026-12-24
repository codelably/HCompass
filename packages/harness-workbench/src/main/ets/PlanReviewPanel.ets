import { IBestButton, IBestTag } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { JobGroup, JobStep, PlanChange, RevisionDraft, planVersion, planStatus, planCalls, planTokens,
  mayAccept, delivery, jobRole } from './Jobs';
import { findingLabel, WorkItem } from './Planning';
import { Workspace } from './Workspace';

@ComponentV2
export struct PlanReviewPanel {
  @Require @Param desk: Workspace;
  @Require @Param group: JobGroup;
  @Event back: () => void = () => {};
  @Local private editing: boolean = false;
  @Local private index: number = -1;
  @Local private text: string = '';
  @Local private note: string = '';
  @Local private preview: RevisionDraft | undefined = undefined;
  private scroll: Scroller = new Scroller();

  private inspect(): void {
    try {
      this.preview = this.desk.previewRevision(this.group, this.index, this.text);
      this.note = '';
    } catch (error) {
      this.note = '请修改步骤内容并确认已启用独立子任务。请求总数不能超过 8 次，预算不足时可另建计划。';
    }
  }

  private async approve(): Promise<void> {
    const draft = this.preview;
    if (!draft) return;
    this.preview = undefined;
    try {
      const run = this.desk.approveRevision(this.group, draft);
      if (this.desk.chat.running) this.back();
      await run;
    } catch (e) {
      this.note = '未启动。请核对版本和模型。已有分支、关联任务或附加证据时请另建计划。';
    }
  }

  @Builder
  hint(text: string) {
    Text(text).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
  }

  @Builder
  title(text: string) {
    Text(text).fontSize(16).lineHeight(23).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  evidence() {
    this.title(this.group.plan?.brief.goal ?? '')
    this.hint(planStatus(this.group))
    Text(delivery(this.group)).padding(14).borderRadius(12).width('100%').backgroundColor($r('app.color.wb_soft'))
      .fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
    ForEach(this.group.plan?.brief.conditions ?? [], (condition: string, i: number) => {
      Column({ space: 7 }) {
        Row({ space: 10 }) {
          Text(condition).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
          IBestTag({ text: findingLabel(this.group.findings?.[i]?.status ?? ''), color: $r('app.color.wb_tint'),
            textColor: $r('app.color.wb_accent') })
        }.width('100%')
        this.hint(this.group.findings?.[i]?.reason ?? '')
        if (this.group.findings?.[i]?.quote) { this.hint('原文 · ' + this.group.findings?.[i]?.quote) }
      }.width('100%').padding(14).alignItems(HorizontalAlign.Start).borderRadius(12)
        .border({ width: 1, color: $r('app.color.wb_border') })
    })
    if (!this.group.accepted && !mayAccept(this.group)) {
      this.hint('还缺少符合条件的原文依据，暂不能通过验收。')
    }
    ForEach(this.group.changes ?? [], (change: PlanChange, i: number) => {
      this.title('v' + (i + 1) + ' · 已退回步骤 ' + (change.index + 1))
      this.hint('原要求 · ' + change.previous)
      this.hint('原终稿 · ' + change.delivery)
    })
  }

  @Builder
  impact(edit: RevisionDraft) {
    this.title('v' + edit.version + ' → v' + (edit.version + 1))
    this.hint('新要求 · ' + edit.task)
    ForEach(this.group.steps, (step: JobStep, i: number) => {
      Row({ space: 10 }) {
        Text((i + 1) + '  ' + jobRole(step.spec.role)).fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(edit.affected.includes(i) ? '重新执行' : '复用结果').fontSize(14)
          .fontColor(edit.affected.includes(i) ? $r('app.color.wb_accent') : $r('app.color.wb_muted'))
      }.width('100%').padding(14).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
    })
    this.hint('本次最多再请求 ' + edit.affected.length + ' 次。累计请求上限 ' +
      this.group.plan?.brief.maxCalls + ' → ' + edit.ceiling + '，已上报 ' + planTokens(this.group) +
      ' / ' + this.group.plan?.brief.tokenLimit + ' Token。')
    this.hint('仅发送目标、条件、步骤和依赖结果，不重新读取副本。' +
      (this.desk.destination ? '将请求 ' + this.desk.chat.model + ' · ' + this.desk.destination + '，可能计费。' : '本地演示不联网。'))
    if (this.group.stepModel) {
      this.hint('步骤 ' + (this.group.stepModel.step + 1) + ' · ' + this.group.stepModel.role.label + ' · ' + this.group.stepModel.role.endpoint)
    }
  }

  @Builder
  editStep() {
    this.title('选择要退回的步骤')
    this.hint('已请求 ' + planCalls(this.group) + ' 次。只修改这一步，依赖它的后续步骤和验收会重新执行。')
    ForEach(this.group.plan?.items ?? [], (step: WorkItem, i: number) => {
      Column({ space: 5 }) {
        Text((i + 1) + '  ' + jobRole(step.role)).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor(this.index === i ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
        Text(step.task).fontSize(14).fontColor($r('app.color.wb_muted'))
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).borderRadius(10)
        .backgroundColor(this.index === i ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
        .onClick(() => { this.index = i; this.text = step.task; this.note = ''; })
    })
    TextArea({ text: this.text, placeholder: '选择步骤后修改要求' }).maxLength(300).height(106)
      .enabled(this.index >= 0).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
      .onChange((value: string) => { this.text = value; this.note = ''; })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          this.note = '';
          if (this.preview) this.preview = undefined;
          else if (this.editing) this.editing = false;
          else this.back();
        } })
        Text(this.preview ? '核对修订范围' : this.editing ? '退回修订' : '核对验收')
          .layoutWeight(1).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        IBestTag({ text: '计划 v' + planVersion(this.group), color: $r('app.color.wb_tint'), textColor: $r('app.color.wb_accent') })
      }.height(48).width('100%')
      Scroll(this.scroll) {
        Column({ space: 14 }) {
          if (this.preview) { this.impact(this.preview) }
          else if (this.editing) { this.editStep() }
          else { this.evidence() }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).align(Alignment.Top)
      if (this.note) { this.hint(this.note) }
      Row({ space: 10 }) {
        if (this.editing) {
          IBestButton({ text: this.preview ? '批准修订并执行' : '预览影响范围', btnBorderRadius: 9,
            disabled: this.index < 0 || !this.text.trim(), btnWidth: '100%', color: $r('app.color.wb_action'),
            onBtnClick: () => { if (this.preview) this.approve(); else { this.inspect(); this.scroll.scrollEdge(Edge.Top); } } })
        } else if (!this.group.accepted) {
          if (!this.group.fork && !this.group.chosen && planVersion(this.group) < 4) {
            IBestButton({ text: '退回修订', btnBorderRadius: 9, plain: true, btnWidth: '100%',
              color: $r('app.color.wb_accent'), onBtnClick: () => { this.editing = true; this.scroll.scrollEdge(Edge.Top); } }).layoutWeight(1)
          }
          IBestButton({ text: '确认验收', btnBorderRadius: 9, btnWidth: '100%', color: $r('app.color.wb_action'),
            disabled: !mayAccept(this.group), onBtnClick: () => {
              if (this.desk.acceptPlan(this.group)) this.back();
              else this.note = '状态已变化，请回到当前会话重新核对。';
            } }).layoutWeight(1)
        }
      }.width('100%')
    }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).padding(16)
  }
}
