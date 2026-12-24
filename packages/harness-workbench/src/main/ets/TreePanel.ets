import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { briefText, Finding, findingLabel } from './Planning';
import { JobGroup, JobStep, RoleBinding, Evidence, jobRole, family, forkPoints, planCalls, planTokens, pathCalls,
  pathTokens, treeUsage, treeStatus, treeOutput } from './Jobs';

interface TreeRow {
  node: JobGroup;
  name: string;
  depth: number;
  from: string;
}

function complete(node: JobGroup): boolean {
  return node.steps.every((step: JobStep) => step.status === 'completed');
}

function rowsFor(nodes: JobGroup[]): TreeRow[] {
  const rows: TreeRow[] = [];
  const visit = (node: JobGroup, depth: number, origin: string): void => {
    if (rows.some((row: TreeRow) => row.node.operation === node.operation)) return;
    const name = node.fork ? '分支 ' + (nodes.filter((item: JobGroup) => !!item.fork).indexOf(node) + 1) : '原任务';
    rows.push({ node, name, depth, from: origin });
    for (const next of nodes) {
      if (next.fork?.parent === node.operation) visit(next, depth + 1, name);
    }
  };
  for (const node of nodes) {
    if (!node.fork || !nodes.some((other: JobGroup) => other.operation === node.fork?.parent)) {
      visit(node, 0, node.fork ? '早期记录' : '');
    }
  }
  return rows;
}

@ComponentV2
export struct TreePanel {
  @Require @Param desk: Workspace;
  @Require @Param operation: string;
  @Event back: () => void = () => {};
  @Event exitPage: () => void = () => {};
  @Local private rows: TreeRow[] = [];
  @Local private focusRow: TreeRow | undefined = undefined;
  @Local private visibleRows: TreeRow[] = [];
  @Local private previous: TreeRow | undefined = undefined;
  @Local private usage: string = '';
  @Local private through: number = 0;
  @Local private strategy: string = '';
  @Local private binding: RoleBinding | undefined = undefined;
  @Local private busy: boolean = false;
  @Local private note: string = '';
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void { this.refresh(this.operation); }

  private refresh(id: string): void {
    this.through = 0;
    this.binding = undefined;
    this.note = '';
    const current = this.desk.groups.find((g: JobGroup) => g.operation === id);
    if (!current) {
      this.visibleRows = [];
      this.focusRow = undefined;
      this.rows = [];
      this.note = '任务已不在当前会话的最近记录中。';
      return;
    }
    const nodes = family(this.desk.groups, current);
    this.rows = rowsFor(nodes);
    this.usage = treeUsage(nodes);
    this.focusRow = this.rows.find((row: TreeRow) => row.node.operation === id);
    this.visibleRows = this.focusRow ? [this.focusRow] : [];
    this.previous = this.rows.find((row: TreeRow) => row.node.operation === current.fork?.parent);
    this.scroll.scrollEdge(Edge.Top);
  }

  private prepare(group: JobGroup): void {
    this.through = forkPoints(group).slice(-1)[0] ?? 0;
    this.strategy = this.desk.destination ? '' : '先说明风险，补充异常时的回退方案。';
    this.binding = undefined;
    this.note = '';
    this.scroll.scrollEdge(Edge.Top);
  }

  private async run(parent: JobGroup): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.note = '';
    this.scroll.scrollEdge(Edge.Top);
    try {
      const id = await this.desk.forkJobs(parent, this.through, this.strategy, this.binding);
      this.refresh(id);
    } catch (err) {
      this.note = '无法创建分支。请检查原任务、模型配置与委派开关，再重新进入执行树。';
    } finally { this.busy = false; }
  }

  private choose(group: JobGroup): void {
    try {
      this.desk.chooseDelivery(group);
      this.refresh(group.operation);
    } catch (err) { this.note = '无法选定，请重新核对任务状态。'; }
  }

  @Builder
  title(value: string) {
    Text(value).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
  }

  @Builder
  summary(row: TreeRow) {
    Row({ space: 8 }) {
      if (row.depth > 0) {
        Text('└').fontSize(22).fontColor($r('app.color.wb_accent')).margin({ left: (row.depth - 1) * 12 })
      }
      Column({ space: 5 }) {
        Row({ space: 8 }) {
          Text(row.name + (row.node.chosen ? ' · 已选交付' : '')).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.wb_text')).layoutWeight(1)
          Text(this.focusRow?.node.operation === row.node.operation ? '当前查看' : '查看')
            .fontSize(13).fontColor($r('app.color.wb_accent'))
        }.width('100%')
        if (row.node.fork) {
          this.hint('来自' + row.from + ' · 复用前 ' + row.node.fork.through + ' 步')
        }
        this.hint(treeStatus(row.node))
        this.hint('本次 ' + planCalls(row.node) + ' 次请求 · 上报 ' + planTokens(row.node) + ' Token')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).padding(12).borderRadius(9)
        .backgroundColor(this.focusRow?.node.operation === row.node.operation ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
        .onClick(() => this.refresh(row.node.operation))
    }.width('100%')
  }

  @Builder
  output(row: TreeRow) {
    Column({ space: 8 }) {
      this.title(row.name + ' · ' + (row.node.chosen ? '已选交付' : '交付内容'))
      if (row.node.fork) {
        this.hint(row.node.fork.model)
        this.hint('策略 · ' + row.node.fork.strategy)
      }
      if (complete(row.node)) {
        Text(treeOutput(row.node)).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
        ForEach(row.node.findings ?? [], (item: Finding, i: number) => {
          this.hint(findingLabel(item.status) + ' · ' + (row.node.plan?.brief.conditions[i] ?? ''))
          this.hint(item.reason + (item.quote ? ' · 「' + item.quote + '」' : ''))
        })
        ForEach(row.node.evidence ?? [], (proof: Evidence) => { this.hint(proof.detail) })
      } else {
        this.hint(treeStatus(row.node) + '，返回任务进度查看剩余步骤。')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  overview(row: TreeRow) {
    this.hint(this.usage)
    ForEach(this.rows, (entry: TreeRow) => { this.summary(entry) })
    if (forkPoints(row.node).length && this.desk.delegateEnabled && !this.desk.chat.running &&
      this.desk.scheduleRoute === row.node.route && !this.desk.selected) {
      IBestButton({ text: '从检查点分支', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => this.prepare(row.node) })
    }
    if (row.node.fork) {
      this.hint('含分支创建前的来源用量 · ' + pathCalls(row.node) + ' 次请求 · 上报 ' + pathTokens(row.node) + ' Token')
    }
    this.output(row)
    if (complete(row.node)) {
      if (row.node.chosen) {
        IBestButton({ text: '选定交付加入草稿', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => {
          if (this.desk.appendDelivery(row.node)) this.exitPage();
          else this.note = '未加入，请检查草稿长度和当前任务。';
        } })
      } else {
        IBestButton({ text: '选为最终交付', btnBorderRadius: 8, plain: true, color: $r('app.color.wb_action'),
          onBtnClick: () => this.choose(row.node) })
        this.hint('只更新本树的选择。请先核实缺项与引文，选定后仍可改选。')
      }
    }
    if (this.previous) {
      Divider()
      this.title('对照来源')
      this.output(this.previous)
    }
  }

  @Builder
  form(row: TreeRow) {
    this.title(row.name + ' · 选择已完成步骤')
    this.hint('保留所选步骤及之前的结果，后续步骤重新执行。原任务保持不变。')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(forkPoints(row.node), (count: number) => {
        IBestButton({ text: count + ' · ' + jobRole(row.node.steps[count - 1].spec.role), plain: this.through !== count,
          buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => { this.through = count; } })
          .margin({ right: 8, bottom: 6 })
      })
    }.width('100%')
    this.title('本次策略')
    if (this.desk.destination) {
      TextArea({ text: this.strategy, placeholder: '例如保留事实，优先列出风险和回退动作' })
        .maxLength(300).height(88).onChange((v: string) => { this.strategy = v; })
      IBestButton({ text: '当前主模型', btnBorderRadius: 8, plain: !!this.binding, buttonSize: 'small',
        onBtnClick: () => { this.binding = undefined; } })
      ForEach(this.desk.roleProfiles, (role: RoleBinding) => {
        IBestButton({ text: ['分析员', '复核员', '编辑'][role.index] + '模型', btnBorderRadius: 8, buttonSize: 'small',
          plain: this.binding?.key !== role.key || this.binding?.index !== role.index,
          onBtnClick: () => { this.binding = role; } })
      })
      this.hint('后续步骤统一发往 ' + (this.binding ? this.binding.label + ' · ' + this.binding.endpoint :
        this.desk.chat.model + ' · ' + this.desk.destination))
    } else { this.hint(this.strategy + ' 本地演示使用预设回复。') }
    this.title('核对材料与范围')
    if (row.node.plan) { this.hint(briefText(row.node.plan.brief)) }
    if (row.node.required?.length) { this.hint('必含词 · ' + (row.node.required ?? []).join('、')) }
    ForEach(row.node.steps.filter((s: JobStep) => s.spec.role !== 'correction'), (step: JobStep, i: number) => {
      Column({ space: 5 }) {
        Text((i + 1) + ' · ' + jobRole(step.spec.role) + (i < this.through ? ' · 复用' : ' · 重新执行'))
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
        this.hint(i < this.through ? step.result : step.spec.task)
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
    this.hint('按依赖发送已有结果，可能含先前读取的资料。不会重放文件授权、旧验收或工作站回执。')
    this.hint('含重试最多 ' + (row.node.plan?.brief.maxCalls ?? 8) + ' 次请求，上报达到 ' +
      (row.node.plan?.brief.tokenLimit ?? 8192) + ' Token 后停止新请求。' + (this.desk.destination ? '可能计费。' : '不会联网。'))
    IBestButton({ text: '确认并执行分支', btnBorderRadius: 8, disabled: !this.strategy.trim(), color: $r('app.color.wb_action'),
      onBtnClick: () => { this.run(row.node); } })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.busy) this.desk.pauseJobs();
          else if (this.through && this.focusRow) this.refresh(this.focusRow.node.operation);
          else this.back();
        } })
        Text(this.through ? '从检查点分支' : '任务执行树').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { this.hint(this.note) }
      Scroll(this.scroll) {
        Column({ space: 12 }) {
          if (this.busy) {
            this.hint(this.desk.progress || '正在执行分支…')
            IBestButton({ text: '暂停并保留进度', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.pauseJobs() })
          } else if (this.focusRow) {
            if (this.through) { this.form(this.focusRow) }
            else {
              // 节点切换和改选时替换整个详情，避免按钮继续持有上次渲染的任务快照。
              ForEach(this.visibleRows, (row: TreeRow) => { this.overview(row) },
                (row: TreeRow) => row.node.operation + (row.node.chosen ? '-selected' : '-candidate'))
            }
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
