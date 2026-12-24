import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { BranchRun, BranchCandidate, RepairSource } from './Repair';
import { RoleBinding } from './Jobs';
import { ProjectEdit, diffLines } from './Project';
import { RevisionInfo } from './SessionTools';
import { Workspace } from './Workspace';

function branchName(index: number): string { return index === 0 ? '方案 A' : '方案 B'; }

function statusOf(item: BranchCandidate): string {
  if (item.problem) return item.problem;
  return item.receipt?.feedback ?? '本地预检通过 · 未送验或未关联';
}

@ComponentV2
export struct BranchPanel {
  @Require @Param desk: Workspace;
  @Param source: RepairSource | undefined = undefined;
  @Param files: string[] = [];
  @Event back: () => void = () => {};
  @Event merged: (info: RevisionInfo) => void = () => {};
  @Local private history: BranchRun[] = [];
  @Local private run: BranchRun | undefined = undefined;
  @Local private first: string = '';
  @Local private second: string = '';
  @Local private reviewer: RoleBinding | undefined = undefined;
  @Local private separate: boolean = false;
  @Local private busy: boolean = false;
  @Local private writable: boolean = false;
  @Local private pending: number = -1;
  @Local private note: string = '';
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.history = this.desk.branchHistory();
    if (this.source?.phase === 'demo') {
      this.first = '改成 beta，保留原有格式。';
      this.second = '改成 beta，并标注内测用途。';
    } else if (this.desk.destination) {
      this.reviewer = this.desk.roleProfiles.find((role: RoleBinding) => role.index === 1);
    }
  }

  aboutToDisappear(): void {
    if (this.busy) this.desk.cancelRepair();
  }

  private openRun(run?: BranchRun): void {
    this.note = '';
    this.pending = -1;
    this.run = run;
    this.writable = !!run && this.desk.canChoose(run);
    this.scroll.scrollEdge(Edge.Top);
  }

  private async generate(): Promise<void> {
    if (!this.source || this.busy) return;
    this.note = '';
    this.busy = true;
    this.scroll.scrollEdge(Edge.Top);
    try {
      this.openRun(await this.desk.compareRepairs(this.source, this.files, [this.first, this.second],
        this.separate ? this.reviewer : undefined));
    } catch (err) {
      this.note = '未保存方案。请核对检查点与模型，先处理已有修复草稿或一次性授权。';
    } finally { this.busy = false; }
  }

  private choose(run: BranchRun): void {
    try { this.merged(this.desk.chooseRepair(run, this.pending)); }
    catch (err) {
      this.pending = -1;
      this.note = '未合并。请重新打开方案记录，核对文件版本、失败回执和草稿。';
      this.writable = false;
    }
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
  form(source: RepairSource) {
    this.title('从同一检查点出发')
    this.hint('第 ' + source.round + ' 轮 · ' + source.changeId.slice(0, 12) + ' · ' + this.files.length + ' 份副本')
    this.hint(this.files.join('、'))
    if (source.phase === 'demo') {
      this.hint('本地演示 · 两种写法均将发布渠道改为 beta，不会发送网络请求。')
      this.title('方案 A · 最小修改')
      this.hint(this.first)
      this.title('方案 B · 补充说明')
      this.hint(this.second)
    } else {
      this.title('方案 A · 主模型')
      this.hint(this.desk.chat.model + ' · ' + this.desk.destination)
      TextArea({ text: this.first, placeholder: '第一种策略，例如仅修正边界条件' })
        .height(88).maxLength(600).onChange((v: string) => { this.first = v; })
      this.title(this.separate ? '方案 B · 复核模型' : '方案 B · 主模型')
      if (this.reviewer) {
        Row({ space: 8 }) {
          Text('改用复核模型').layoutWeight(1).fontColor($r('app.color.wb_text'))
          IBestSwitch({ value: this.separate, switchSize: 21, activeColor: $r('app.color.wb_action'),
            onChange: () => { this.separate = !this.separate; } })
        }.width('100%')
        if (this.separate) { this.hint(this.reviewer.label + ' · ' + this.reviewer.endpoint) }
      }
      TextArea({ text: this.second, placeholder: '第二种策略，例如集中处理所有空值' })
        .height(88).maxLength(600).onChange((v: string) => { this.second = v; })
      this.hint('并行发送两次请求，可能分别计费。各自只接收自己的策略、诊断和已选文件名与变更片段。不附加会审汇总、授权窗口或历史。')
    }
    IBestButton({ text: '并行生成两个方案', btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: !this.first.trim() || !this.second.trim() || this.first.trim() === this.second.trim(),
      onBtnClick: () => { this.generate(); } })
    this.hint(source.phase === 'demo' ? '演示仅做本地预检，确认合并前不修改会话副本。' :
      '生成后仅保存在本机会话中。可先送工作站验证，确认合并前不修改副本。')
  }

  @Builder
  card(item: BranchCandidate, index: number, run: BranchRun) {
    Column({ space: 9 }) {
      this.title(branchName(index) + (index === run.winner ? ' · 曾合并' : '') + ' · ' + item.edits.length + ' 项修改')
      this.hint(item.model + ' · ' + (item.tokens ? item.tokens + ' Token' : '未上报用量'))
      this.hint(item.instruction)
      Text(statusOf(item)).fontSize(14).lineHeight(21).fontColor(item.problem || item.receipt?.failure ?
        $r('app.color.wb_text') : $r('app.color.wb_accent'))
      if (item.receipt) { this.hint(item.receipt.detail) }
      ForEach(item.edits, (edit: ProjectEdit, i: number) => {
        Text(edit.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
        Text(diffLines(edit.oldText, '− ')).fontFamily('monospace').fontSize(14).lineHeight(21)
          .width('100%').padding(9).borderRadius(8).fontColor($r('app.color.wb_removed')).backgroundColor($r('app.color.wb_remove_bg')).copyOption(CopyOptions.InApp)
        Text(diffLines(edit.newText, '+ ')).fontFamily('monospace').fontSize(14).lineHeight(21)
          .width('100%').padding(9).borderRadius(8).fontColor($r('app.color.wb_added')).backgroundColor($r('app.color.wb_add_bg')).copyOption(CopyOptions.InApp)
        this.hint(item.reasons[i])
      })
      if (item.changeId) { this.hint('候选变更集 ' + item.changeId.slice(0, 12)) }
      if (this.writable && item.changeId && !item.receipt?.failure) {
        if (this.pending === index) {
          this.hint((item.receipt ? '已关联工作站结果。' : '尚无通过回执。') + '将整组应用到会话副本，另一方案保留供回看。')
          Row({ space: 8 }) {
            IBestButton({ text: '取消', plain: true, btnBorderRadius: 8, onBtnClick: () => { this.pending = -1; } })
            IBestButton({ text: '确认合并', color: $r('app.color.wb_action'), btnBorderRadius: 8, onBtnClick: () => this.choose(run) })
          }
        } else {
          IBestButton({ text: '选择' + branchName(index), plain: true, btnBorderRadius: 8, color: $r('app.color.wb_action'),
            onBtnClick: () => { this.pending = index; } })
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  summary(item: BranchCandidate, index: number) {
    Column({ space: 5 }) {
      Text(branchName(index)).fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
      Text(item.edits.length + ' 项 · ' + (item.tokens ? item.tokens + ' Token' : '用量未知'))
        .fontSize(13).fontColor($r('app.color.wb_muted'))
      Text(item.problem ? '生成或预检失败' : item.receipt?.failure ? '验证失败' :
        item.receipt ? '验证通过' : '待验证').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    }.layoutWeight(1).padding(12).alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_tint'))
  }

  @Builder
  compare(run: BranchRun) {
    this.title('检查点 ' + run.source.changeId.slice(0, 12) + ' · 第 ' + run.source.round + ' 轮')
    this.hint(new Date(run.created).toLocaleString() + ' · ' + run.selected.join('、'))
    Row({ space: 10 }) {
      this.summary(run.options[0], 0)
      this.summary(run.options[1], 1)
    }.width('100%')
    if (run.options[0].changeId && run.options[0].changeId === run.options[1].changeId) {
      this.hint('两个方案生成的变更集相同，共用验证结果。')
    }
    if (!this.writable) {
      this.hint('只读记录 · 已合并、检查点已变化或有待处理的修复。')
    } else if (run.source.phase !== 'demo') {
      this.hint('可在远程 MCP 选择候选变更集暂存并查询验证，失败的方案不能合并。')
    }
    ForEach(run.options, (item: BranchCandidate, index: number) => { this.card(item, index, run) },
      (item: BranchCandidate, index: number) => run.id + '-' + index)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.run && !this.source) this.openRun();
          else this.back();
        } })
        Text(this.run ? '方案对比' : this.source ? '并行修复' : '方案记录')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { this.hint(this.note) }
      Scroll(this.scroll) {
        Column({ space: 12 }) {
          if (this.busy) {
            this.hint('正在独立生成两个方案。停止后不保存本组结果。')
            IBestButton({ text: '停止生成', plain: true, btnBorderRadius: 8, onBtnClick: () => this.desk.cancelRepair() })
          } else if (this.run) { this.compare(this.run) }
          else if (this.source) { this.form(this.source) }
          else {
            this.hint('保留本会话最近 5 组。仅未合并且检查点仍有效的方案可选用。')
            ForEach(this.history, (entry: BranchRun) => {
              Column({ space: 8 }) {
                this.title((entry.winner < 0 ? '未合并' : '曾合并' + branchName(entry.winner)) + ' · ' + entry.source.changeId.slice(0, 12))
                this.hint(new Date(entry.created).toLocaleString() + ' · ' + entry.selected.join('、'))
                IBestButton({ text: '查看对比', btnBorderRadius: 8, plain: true, onBtnClick: () => this.openRun(entry) })
              }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
            })
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
