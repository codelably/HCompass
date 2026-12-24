import { PlanReviewPanel } from './PlanReviewPanel';
import { MenuAction } from './WorkbenchViews';
import { TreePanel } from './TreePanel';
import { RoundActions, RoundForm } from './RoundForm';
import { PlanningPanel } from './PlanningPanel';
import { RunReport } from './RunReport';
import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { planVersion, forkPoints, RoleBinding, awaitingSummary, planCalls, planTokens, replanStop, chainSummary, planStatus, budgetReached, reviewTerms, verdict, jobRole, JobGroup, JobStep, progressText } from './Jobs';
import { Workspace } from './Workspace';

function stateText(status: string): string {
  if (status === 'waiting') return '待确认';
  if (status === 'completed') return '已完成';
  if (status === 'running') return '执行中';
  if (status === 'failed') return '失败';
  if (status === 'blocked') return '依赖未完成';
  if (status === 'interrupted') return '已中断';
  if (status === 'budget') return '预算用完';
  return '等待中';
}

@ComponentV2
export struct JobsPanel {
  @Require @Param desk: Workspace;
  @Event exitPage: () => void = () => {};
  @Local private confirm: string = '';

  @Local private round: boolean = false;
  @Local private planning: boolean = false;
  @Local private reviewing: JobGroup | undefined = undefined;
  @Local private source: JobGroup | undefined = undefined;
  @Local private tree: string = '';
  @Local private inspecting: string = '';
  @Local private adaptive: boolean = false;
  @Local private words: string = '';
  @Local private preparing: boolean = false;
  @Local private goal: string = '';
  @Local private criteria: string = '';
  private session: string = '';
  private route: string = '';

  private prepare(): void {
    this.session = this.desk.chat.session;
    this.route = this.desk.scheduleRoute;
    this.goal = this.desk.destination ? this.desk.goal : '离线验收示例 · 起草项目发布说明';
    this.criteria = this.desk.destination ? '' : '离线验收示例 · 说明文档状态、设备回归和回退方案';
    this.adaptive = false;
    this.words = this.desk.destination ? '' : '回退、发布负责人';
    this.preparing = true;
    this.desk.jobNotice = '';
  }

  private async launch(): Promise<void> {
    const words = this.adaptive ? this.words : '';
    if (this.adaptive) {
      try { if (!reviewTerms(words).length) throw new Error('Missing terms'); }
      catch (err) { this.desk.jobNotice = '请填写 1 至 6 个必含词，每个最多 32 字。'; return; }
    }
    this.preparing = false;
    try { await this.desk.startReview(this.session, this.route, this.goal, this.criteria, words); }
    catch (err) { this.desk.jobNotice = '未启动，请核对当前模型、会话及委派开关。'; }
  }

  @Builder
  reviewForm() {
    Text('目标验收').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    this.hint('分析员拆解验收条件，起草员同时准备初稿。复核员检查遗漏，编辑根据反馈修订一次。')
    if (this.desk.destination) {
      TextArea({ text: this.goal, placeholder: '填写文本交付目标' }).maxLength(600).height(92)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((text: string) => { this.goal = text; })
      TextArea({ text: this.criteria, placeholder: '填写可逐项核对的验收条件' }).maxLength(600).height(108)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((text: string) => { this.criteria = text; })
      this.hint('最多向 ' + this.desk.chat.model + '（' + this.desk.destination +
        '）发起 ' + (this.adaptive ? '6' : '4') + ' 次模型请求，可能计费。只发送填写的目标、条件、必含词和依赖结果。')
    } else {
      this.hint('固定离线示例，使用预设回复，不会联网。')
      Text(this.goal).fontSize(15).fontColor($r('app.color.wb_text'))
      Text(this.criteria).fontSize(15).fontColor($r('app.color.wb_text'))
    }
    Row() {
      Text('自动补齐必含词').fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
      Blank()
      IBestSwitch({ value: this.adaptive, switchSize: 21, activeColor: $r('app.color.wb_action'),
        onChange: () => { this.adaptive = !this.adaptive; } })
    }.width('100%')
    if (this.adaptive) {
      if (this.desk.destination) {
        TextArea({ text: this.words, placeholder: '例如 回退、负责人、发布时间' }).maxLength(240).height(78)
          .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
          .onChange((text: string) => { this.words = text; })
      } else { this.hint(this.words) }
      this.hint('最多 6 个词，用逗号或顿号分隔。逐字检查，缺项时最多再修订两次，仍需人工核实内容。')
    }
    Row({ space: 10 }) {
      IBestButton({ text: '取消', btnBorderRadius: 8, plain: true, onBtnClick: () => { this.preparing = false; this.desk.jobNotice = ''; } })
      IBestButton({ text: this.adaptive ? '确认自动修订' : '确认执行四步', btnBorderRadius: 8, color: $r('app.color.wb_action'),
        disabled: !this.goal.trim() || !this.criteria.trim() || this.desk.chat.running,
        onBtnClick: () => { this.launch(); } })
    }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(21).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  step(item: JobStep, index: number) {
    Row({ space: 12 }) {
      Text((index + 1).toString()).fontSize(14).fontWeight(FontWeight.Bold).textAlign(TextAlign.Center)
        .width(28).height(28).borderRadius(9).fontColor($r('app.color.wb_accent')).backgroundColor($r('app.color.wb_tint'))
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          Text(jobRole(item.spec.role)).fontSize(15)
            .fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
          Blank()
          Text(item.status === 'completed' && item.attempts === 0 ? '已复用' : stateText(item.status)).fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(item.status === 'failed' || item.status === 'interrupted' ? $r('app.color.wb_danger') : $r('app.color.wb_accent'))
        }.width('100%')
        Text(item.spec.task).fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
        this.hint((item.spec.dependsOn?.length ?
          '依赖步骤 ' + (item.spec.dependsOn ?? []).map((n: number) => n + 1).join('、') : '独立执行') +
          '  ·  已尝试 ' + item.attempts + ' 次')
        if (item.result && item.status === 'completed') {
          Text(item.result).width('100%').padding(12).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text'))
            .backgroundColor($r('app.color.wb_soft')).borderRadius(9).copyOption(CopyOptions.InApp)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.alignItems(VerticalAlign.Top).width('100%')
  }

  @Builder
  controls(group: JobGroup) {
    if (this.desk.chat.running) {
      if (group.roundtable) {
        IBestButton({ text: '暂停并保留进度', btnBorderRadius: 8, plain: true, buttonSize: 'small',
          onBtnClick: () => this.desk.pauseJobs() })
      } else {
      IBestButton({ text: '停止任务', btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => this.desk.cancel() })
      }
    } else if (group.steps.every((item: JobStep) => item.status === 'completed')) {
      if (group.roundtable || group.plan || group.steps[3]?.spec.role === 'editor') {
        IBestButton({ text: group.roundtable ? '汇总加入草稿' : group.plan ? '终稿加入草稿' : '修订稿加入草稿', btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
          onBtnClick: () => {
            if (this.desk.appendResults(group, true)) this.exitPage();
            else this.desk.jobNotice = '请退出扩展或精简草稿后重试。';
          } })
      }
      IBestButton({ text: '结果加入草稿', btnBorderRadius: 8, plain: true, buttonSize: 'small', color: $r('app.color.wb_action'),
        onBtnClick: () => {
          if (this.desk.appendResults(group)) this.exitPage();
          else this.desk.jobNotice = '请退出扩展或精简草稿后重试。';
        } })
    } else if (budgetReached(group)) {
      this.hint('本轮预算用完，已保留执行记录。')
    } else if (awaitingSummary(group) && this.desk.delegateEnabled && !this.desk.selected && group.route === this.desk.scheduleRoute) {
      RoundActions({ group, desk: this.desk })
    } else if (!this.desk.canResume(group)) {
      this.hint('请切回原模型、启用独立子任务并核对未决操作，再继续。')
    } else if (this.confirm === group.operation) {
      if (group.grant) { this.hint('原授权仍适用，未读取的步骤可读取一次 ' + group.grant.name + '。副本变化后需重新规划。') }
      if (group.fork) {
        this.hint('只继续未完成步骤，按原策略向 ' + group.fork.model + ' 发送任务和依赖结果，不含工具，可能计费。')
      } else {
      this.hint(group.roundtable?.models?.length ? '按上方角色配置重发未完成步骤。已使用的副本授权不会重放，重试可能计费。' : this.desk.destination ? '将未完成的任务和所依赖的结果发给 ' + this.desk.chat.model + '（' +
        this.desk.destination + '）。已中断的请求可能已计费，继续将重新发起请求。' : '仅继续本地示例，不会联网。')
      }
      Row({ space: 10 }) {
        IBestButton({ text: '取消', btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => { this.confirm = ''; } })
        IBestButton({ text: '确认继续', btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
          onBtnClick: () => { this.confirm = ''; this.desk.resumeJobs(group); } })
      }
    } else {
      IBestButton({ text: '继续未完成步骤', btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
        onBtnClick: () => { this.confirm = group.operation; } })
    }
  }

  @Builder
  progressPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回会话', action: () => this.exitPage() })
        Text('任务进度').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        this.hint('本会话 · 最近 10 组')
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.desk.jobNotice) { Text(this.desk.jobNotice).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted')) }
      Scroll() {
        Column({ space: 16 }) {
          if (this.preparing) {
            this.reviewForm()
          } else if (!this.desk.chat.running && !this.desk.selected && this.desk.delegateEnabled) {
            Column() {
              MenuAction({ icon: 'friends-o', title: '并行会审', detail: '分别收集意见，再交给编辑汇总', action: () => { this.round = true; } })
              MenuAction({ icon: 'todo-list-o', title: '动态规划', detail: '先审阅计划和预算，再批准执行',
                action: () => { this.source = undefined; this.planning = true; } })
              MenuAction({ icon: 'completed-o', title: '发起目标验收', detail: '按验收条件检查交付内容', action: () => this.prepare() })
            }.width('100%')
            Divider().color($r('app.color.wb_border'))
          } else if (!this.desk.delegateEnabled) {
            this.hint('在「文件与记忆 → 子任务」打开独立子任务，可使用并行会审、动态规划或四步目标验收。')
          }
          if (!this.preparing) {
            ForEach(this.desk.groups, (group: JobGroup, index: number) => {
              Column({ space: 16 }) {
                Row() {
                  Text(group.fork ? '任务分支' : group.roundtable ? '并行会审' : group.plan ? '动态规划' : group.steps[3]?.spec.role === 'editor' ? '目标验收' : index === 0 ? '最近任务' : '历史任务').fontSize(16).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.wb_text'))
                  Blank()
                  Text(progressText(group)).fontSize(14).fontColor($r('app.color.wb_accent'))
                }.width('100%')
                if (group.fork) {
                  this.hint('复用前 ' + group.fork.through + ' 步 · ' + group.fork.model)
                  this.hint(group.fork.strategy)
                }
                if (group.chosen) { this.hint('已选定为最终交付') }
                if (group.roundtable) {
                  this.hint(group.roundtable.goal)
                  if (group.roundtable.changeId) { this.hint('已绑定变更集 · ' + group.roundtable.changeId.slice(0, 12)) }
                  if (group.pause) { this.hint('检查点 · ' + group.pause + '，保留已完成意见。') }
                  ForEach(group.roundtable.models ?? [], (role: RoleBinding) => {
                    this.hint(jobRole(group.steps[role.index].spec.role) + ' · ' + role.label + ' · ' + role.endpoint)
                  })
                  this.hint('请求 ' + planCalls(group) + ' / ' + group.roundtable.maxCalls + ' · 上报 ' +
                    planTokens(group) + ' / ' + group.roundtable.tokenLimit + ' Token')
                  if (group.grant) { this.hint(jobRole(group.steps[group.grant.index].spec.role) + ' · ' +
                    group.grant.name + (group.steps[group.grant.index].reads ? ' · 已读取' : ' · 未读取')) }
                }
                if (group.plan) {
                  this.hint(group.plan.brief.goal)
                  this.hint(planStatus(group))
                  if (group.findings && !this.desk.chat.running) {
                    IBestButton({ text: '核对验收 · v' + planVersion(group), buttonSize: 'small', btnBorderRadius: 8,
                      color: $r('app.color.wb_action'), onBtnClick: () => { this.reviewing = group; } })
                  }
                  if (group.stepModel) {
                    this.hint('步骤 ' + (group.stepModel.step + 1) + ' · ' + group.stepModel.role.label + ' · ' + group.stepModel.role.endpoint)
                  }
                  if (group.plan.trail) { this.hint(chainSummary(group)) }
                  if (replanStop(group)) { this.hint(replanStop(group)) }
                  if (!group.accepted && !replanStop(group) && group.findings && this.desk.delegateEnabled && !this.desk.chat.running && !this.desk.selected &&
                    group.route === this.desk.scheduleRoute) {
                    IBestButton({ text: '根据反馈重排', btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
                      onBtnClick: () => { this.source = group; this.planning = true; } })
                  }
                }
                if (group.required?.length) { this.hint(verdict(group)) }
                if (!this.desk.chat.running && (group.fork || forkPoints(group).length ||
                  this.desk.groups.some((child: JobGroup) => child.fork?.parent === group.operation))) {
                  IBestButton({ text: '任务执行树', btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
                    onBtnClick: () => { this.tree = group.operation; } })
                }
                IBestButton({ text: '执行记录与证据', btnBorderRadius: 8, plain: true, buttonSize: 'small',
                  color: $r('app.color.wb_action'), onBtnClick: () => { this.inspecting = group.operation; } })
                ForEach(group.steps, (item: JobStep, i: number) => {
                  Divider()
                  this.step(item, i)
                  if (item.copy) { this.hint(item.copy.name + (item.reads ? ' · 已读一次' : ' · 授权读取一次')) }
                  if (item.follow) { this.hint('追问 · ' + item.follow.question) }
                  if (((group.roundtable && i < 2) || group.plan) && item.status === 'running' && index === 0) {
                    IBestButton({ text: '停止' + jobRole(item.spec.role), btnBorderRadius: 8, plain: true, buttonSize: 'small',
                      onBtnClick: () => this.desk.stopParticipant(group, i) })
                  }
                })
                if (group.reviewTokens && !group.roundtable) { this.hint('首次执行上报 ' + group.reviewTokens + ' Token') }
                if (group.retryTokens > 0 && !group.roundtable) { this.hint('继续执行时上报 ' + group.retryTokens + ' Token') }
                if (!this.desk.chat.running || index === 0) { this.controls(group) }
              }.width('100%').padding(18).alignItems(HorizontalAlign.Start).borderRadius(9)
                .border({ width: 1, color: $r('app.color.wb_border') })
            })
          }
          this.hint('继续执行保留原只读授权。不会写入文件、保存待办或调用远程工具。')
        }.width('100%').padding({ bottom: 30 })
      }.layoutWeight(1).align(Alignment.Top)
    }.constraintSize({ maxWidth: 720 }).width('100%').height('100%').padding(16)
  }

  build() {
    if (this.reviewing) {
      PlanReviewPanel({ desk: this.desk, group: this.reviewing, back: () => { this.reviewing = undefined; } })
    } else if (this.tree) {
      TreePanel({ desk: this.desk, operation: this.tree, back: () => { this.tree = ''; }, exitPage: () => this.exitPage() })
    } else if (this.round) {
      RoundForm({ desk: this.desk, back: () => { this.round = false; } })
    } else if (this.planning) {
      PlanningPanel({ desk: this.desk, parentGroup: this.source, back: () => { this.planning = false; } })
    } else if (this.inspecting) {
      RunReport({ desk: this.desk, exitPage: () => this.exitPage(), operation: this.inspecting, back: () => { this.inspecting = ''; } })
    } else { this.progressPage() }
  }
}
