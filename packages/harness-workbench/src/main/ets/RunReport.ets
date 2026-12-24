import { ProjectEdit, diffLines } from './Project';
import { timeline, TimelineItem, RoleBinding } from './Jobs';
import { RevisionFrame } from './SessionTools';
import { RevisionInfo } from './SessionTools';
import { RepairPanel } from './RepairPanel';
import { RepairSource } from './Repair';
import { ProposedPlan, Finding, findingLabel } from './Planning';
import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { chainSummary, replanStop, delivery, planCalls, planTokens, planStatus, Evidence, FileVersion, JobAttempt, JobGroup, JobStep, jobRole, verdict } from './Jobs';
import { Workspace } from './Workspace';

function stamp(time: number): string {
  return new Date(time).toLocaleString();
}

@ComponentV2
export struct RunReport {
  @Require @Param desk: Workspace;
  @Local private lineage: RevisionInfo | undefined = undefined;
  aboutToAppear(): void {
    this.lineage = this.desk.currentRevision();
  }

  @Local private repair: RepairSource | undefined = undefined;
  @Require @Param operation: string;
  @Event exitPage: () => void = () => {};
  @Event back: () => void = () => {};
  @Local private note: string = '';
  @Local private expanded: boolean = false;
  @Local private comparing: boolean = false;
  @Builder
  hint(label: string) {
    Text(label).width('100%').fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted'))
      .copyOption(CopyOptions.InApp)
  }

  @Builder
  section(label: string) {
    Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  assessment(group: JobGroup, plan: ProposedPlan) {
    this.section(planStatus(group))
    this.hint((plan.brief.parent ? '根据反馈重排 · ' : '') + plan.brief.goal)
    this.hint('请求 ' + planCalls(group) + ' / ' + plan.brief.maxCalls + ' 次 · 已上报 ' +
      planTokens(group) + ' / ' + plan.brief.tokenLimit + ' Token' + (group.fork ? '（仅分支新增）' : '（含规划）'))
    if (plan.trail) { this.hint(chainSummary(group)) }
    if (replanStop(group)) { this.hint(replanStop(group)) }
    if (plan.brief.link) {
      this.section('引用的任务交付')
      this.hint(plan.brief.link.text)
    }
    if (group.grant) {
      this.section('只读授权')
      this.hint('步骤 ' + (group.grant.index + 1) + ' · ' + group.grant.name + ' · ' +
        (group.steps[group.grant.index].reads ? '已读取一次' : '未读取'))
    }
    if (group.steps[group.steps.length - 2].status === 'completed') {
      this.section('终稿')
      this.hint(delivery(group))
    }
    ForEach(plan.brief.conditions, (condition: string, i: number) => {
      Column({ space: 6 }) {
        this.section((group.findings ? findingLabel(group.findings[i].status) : '待验收') + ' · ' + condition)
        if (group.findings) {
          this.hint(group.findings[i].reason)
          if (group.findings[i].quote) { this.hint('「' + group.findings[i].quote + '」') }
        }
      }.padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft')).width('100%').alignItems(HorizontalAlign.Start)
    })
    if (group.findings) {
      this.hint('引文已按原文匹配。请人工复核含义和事实，模型判断不能证明测试已执行。')
    }
  }

  @Builder
  diff(before: string, after: string) {
    Text(diffLines(before, '− ')).width('100%').padding(10).borderRadius(10).fontSize(14).lineHeight(21)
      .backgroundColor($r('app.color.wb_remove_bg')).fontColor($r('app.color.wb_removed')).copyOption(CopyOptions.InApp)
    Text(diffLines(after, '+ ')).width('100%').padding(10).borderRadius(10).fontSize(14).lineHeight(21)
      .backgroundColor($r('app.color.wb_add_bg')).fontColor($r('app.color.wb_added')).copyOption(CopyOptions.InApp)
  }

  @Builder
  detail(group: JobGroup) {
    if (group.roundtable) {
      this.section('并行会审')
      this.hint(group.roundtable.goal)
      this.hint('请求 ' + planCalls(group) + ' / ' + group.roundtable.maxCalls + ' · 上报 ' +
        planTokens(group) + ' / ' + group.roundtable.tokenLimit + ' Token')
    }
    if (group.plan) { this.assessment(group, group.plan) }
    if (group.required?.length) {
      this.section(verdict(group))
      this.hint('逐字检查 · ' + (group.required ?? []).join('、'))
    }
    if (group.fork) {
      this.hint('复用前 ' + group.fork.through + ' 步 · ' + group.fork.model)
      this.hint('分支策略 · ' + group.fork.strategy)
    }
    this.hint('创建于 ' + stamp(group.created))
    if (group.pause) { this.hint('检查点 · ' + group.pause) }
    if (group.roundtable?.changeId) { this.hint('绑定变更集 · ' + group.roundtable.changeId) }
    ForEach(group.roundtable?.models ?? [], (role: RoleBinding) => {
      this.hint(jobRole(group.steps[role.index].spec.role) + ' · ' + role.label + ' · ' + role.endpoint)
    })
    Row({ space: 8 }) {
      IBestButton({ text: this.expanded ? '收起时间线' : '执行时间线', plain: true, btnBorderRadius: 8, buttonSize: 'small',
        onBtnClick: () => { this.expanded = !this.expanded; } })
      if (group.steps.some((s: JobStep) => !!s.follow) || (this.lineage && this.lineage.group === group.operation)) {
        IBestButton({ text: this.comparing ? '收起对比' : '跨轮对比', plain: true, btnBorderRadius: 8, buttonSize: 'small',
          onBtnClick: () => { this.comparing = !this.comparing; } })
      }
    }
    if (this.expanded) {
      Column({ space: 10 }) {
        ForEach(timeline(group), (item: TimelineItem) => {
          Row({ space: 10 }) {
            Text('●').fontSize(11).fontColor($r('app.color.wb_action'))
            Column({ space: 3 }) {
              Text(item.summary).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_text'))
              Text(stamp(item.time)).fontSize(12).fontColor($r('app.color.wb_muted'))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%')
        })
      }.padding(14).width('100%').borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    }
    if (this.comparing) {
      ForEach(group.steps, (step: JobStep) => {
        if (step.follow && step.status === 'completed') {
          this.section(jobRole(step.spec.role) + ' · 追问前后')
          this.hint(step.follow.question)
          this.diff(step.follow.previous, step.result)
        }
      })
      if (this.lineage && this.lineage.group === group.operation) {
        ForEach(this.lineage.frames ?? [], (frame: RevisionFrame) => {
          this.section(frame.previous.slice(0, 8) + ' → ' + frame.id.slice(0, 8))
          this.hint(stamp(frame.time) + ' · ' + frame.tokens + ' Token')
          ForEach(frame.delta, (change: ProjectEdit) => {
            this.hint(change.name)
            this.diff(change.oldText, change.newText)
          })
        })
      }
    }
    Column({ space: 12 }) {
      ForEach(group.steps, (step: JobStep, i: number) => {
        Column({ space: 4 }) {
          Row() {
            Text((i + 1) + '  ' + jobRole(step.spec.role)).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.wb_text'))
            Blank()
            Text(group.fork && i < group.fork.through ? '复用检查点' : '尝试 ' + step.attempts + ' 次').fontSize(13).fontColor($r('app.color.wb_accent'))
          }.width('100%')
          ForEach(step.trace ?? [], (attempt: JobAttempt) => {
            this.hint(stamp(attempt.started) + ' · ' + (attempt.status === 'completed' ? '完成' :
              attempt.status === 'failed' ? '失败' : attempt.status === 'running' ? '进行中' : '中断') +
              (attempt.ended ? ' · ' + Math.max(0, attempt.ended - attempt.started) + ' ms' : '') +
              (attempt.tokens ? ' · ' + attempt.tokens + ' Token' : ''))
          })
          if (step.copy) { this.hint(step.copy.name + (step.reads ? ' · 已读取一次' : ' · 未读取')) }
          if (step.follow) {
            this.hint('首次意见 · ' + step.follow.previous)
            this.hint('追问 · ' + step.follow.question)
          }
          if (!group.plan && step.result && (group.roundtable || i === group.steps.length - 1)) {
            Text(step.result).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      })
    }.alignItems(HorizontalAlign.Start).padding(14).width('100%').borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    if (this.lineage && this.lineage.group === group.operation) {
      this.rounds(group, this.lineage)
    }
    if (this.desk.autoRepairId && this.lineage?.group === group.operation) {
      this.hint('变更集 ' + this.desk.autoRepairId.slice(0, 12) + ' · 下次关联失败回执时可生成一次修订建议。')
      IBestButton({ text: '撤销一次性授权', buttonSize: 'small', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.revokeNext() })
    }
    this.section('验收证据')
    this.hint('仅保存在本机。可记录当前副本摘要，或在远程工具中查询工作站结果并关联。')
    if (this.desk.names.length && group.steps.every((step: JobStep) => step.status === 'completed')) {
      IBestButton({ text: '记录副本版本', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_action'),
        onBtnClick: () => {
          try { this.desk.captureFiles(group); this.note = '已保存文件摘要与检查结果。'; }
          catch (err) { this.note = '版本未保存，请检查是否重复、记录已变更或达到 8 条上限。'; }
        } })
    }
    if (this.note) { Text(this.note).fontSize(14).fontColor($r('app.color.wb_muted')) }
    ForEach(group.evidence ?? [], (item: Evidence) => {
      Column({ space: 8 }) {
        this.section(item.source)
        this.hint(stamp(item.captured))
        Text(item.detail).width('100%').fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text'))
          .copyOption(CopyOptions.InApp)
        ForEach(item.files, (file: FileVersion) => {
          this.hint(file.name + '\n' + file.digest)
        })
        if ((item.failure === 'test' || item.failure === 'build') && item.changeId) {
          IBestButton({ text: '审阅诊断并修复', buttonSize: 'small', btnBorderRadius: 8,
            color: $r('app.color.wb_action'), onBtnClick: () => {
              try {
                this.repair = this.desk.repairSource(group.operation, item.changeId ?? '');
                this.note = '';
              } catch (err) { this.note = '请启用文件与只读命令，核对原模型、最新变更集及失败回执。每条修订链最多三轮。'; }
            } })
        }
        if (item.failure) {
          IBestButton({ text: '准备排查草稿', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            color: $r('app.color.wb_action'), onBtnClick: () => {
              if (this.desk.draftDiagnosis(group, item)) this.exitPage();
              else this.note = '请核对最新回执和副本版本，并先处理已有草稿、扩展或附件。';
            } })
        }
        if (item.files.length) {
          IBestButton({ text: '与当前副本核对', buttonSize: 'small', btnBorderRadius: 8, plain: true,
            color: $r('app.color.wb_action'), onBtnClick: () => {
              try { this.note = stamp(item.captured) + ' · ' + this.desk.compareFiles(group, item); }
              catch (err) { this.note = '无法核对，请重新打开。'; }
            } })
        }
      }.padding(14).width('100%').alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
    ActivityLog({ desk: this.desk })
  }

  private latestReview(group: JobGroup, id: string): string {
    const last = group.evidence?.filter((entry: Evidence) => entry.changeId === id).slice(-1)[0];
    return last?.feedback ?? '尚未关联复验回执';
  }

  @Builder
  rounds(group: JobGroup, revision: RevisionInfo) {
    this.section('修订与复验')
    this.hint('已应用的修订请求共上报 ' + revision.tokens + ' Token')
    ForEach(revision.history, (id: string, i: number) => {
      Column({ space: 6 }) {
        this.section((i ? '修订 ' + i : '初次变更') + ' · ' + id.slice(0, 12))
        this.hint(this.latestReview(group, id))
      }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
  }

  build() {
    if (this.repair) {
      RepairPanel({ desk: this.desk, source: this.repair, back: () => { this.lineage = this.desk.currentRevision(); this.repair = undefined; } })
    } else { this.reportPage() }
  }

  @Builder
  reportPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回任务进度', action: () => this.back() })
        Text('执行记录与证据').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      Scroll() {
        Column({ space: 12 }) {
          ForEach(this.desk.groups.filter((g: JobGroup) => g.operation === this.operation), (item: JobGroup) => {
            this.detail(item)
          })
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 24 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}

@ComponentV2
export struct ActivityLog {
  @Require @Param desk: Workspace;
  @Local private entries: string[] = [];
  @Local private showLog: boolean = false;

  build() {
    Column({ space: 10 }) {
      IBestButton({ text: this.showLog ? '收起会话日志' : '查看会话日志', plain: true, btnBorderRadius: 8,
        color: $r('app.color.wb_action'), onBtnClick: () => {
          this.showLog = !this.showLog;
          if (this.showLog) {
            try { this.entries = this.desk.activity(); } catch (err) { this.entries = ['读取会话日志失败']; }
          }
        } })
      if (this.showLog) {
        Text('整个会话最近 40 条工具、审批、用量及结束事件，按序号倒序显示。').fontSize(14).fontColor($r('app.color.wb_muted'))
        if (!this.entries.length) { Text('暂无会话事件。').fontSize(14).fontColor($r('app.color.wb_muted')) }
        ForEach(this.entries, (line: string) => { Text(line).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text')).width('100%') })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
