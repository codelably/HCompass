import { BranchPanel } from './BranchPanel';
import { SourcePicker } from './SourcePicker';
import { SourceWindow } from './CodeScope';
import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ProjectEdit, diffLines } from './Project';
import { RepairSource, RepairPreview } from './Repair';
import { ChangeEntry, RevisionInfo } from './SessionTools';
import { Workspace } from './Workspace';

@ComponentV2
export struct RepairPanel {
  @Require @Param desk: Workspace;
  @Require @Param source: RepairSource;
  @Event back: () => void = () => {};
  @Local private branching: boolean = false;
  @Local private picking: boolean = false;
  @Local private windows: SourceWindow[] = [];
  @Local private followup: string = '';
  @Local private shared: string[] = [];
  @Local private accepted: string[] = [];
  @Local private note: string = '';
  @Local private instruction: string = '';
  @Local private preview: RepairPreview | undefined = undefined;
  @Local private saved: RevisionInfo | undefined = undefined;
  @Local private opinion: string = '';
  @Local private sendOpinion: boolean = false;
  @Local private next: ChangeEntry[] = [];
  @Local private requirement: string = '';
  private scroll: Scroller = new Scroller();
  @Local private busy: boolean = false;

  aboutToAppear(): void {
    this.opinion = this.desk.reviewOpinion(this.source);
    const draft = this.desk.restoreRepair(this.source);
    if (draft) {
      this.sendOpinion = !!draft.opinion;
      this.shared = draft.selected;
      this.windows = draft.windows ?? [];
      this.instruction = draft.instruction;
      this.preview = draft;
    } else if (this.source.phase === 'demo') {
      this.shared = this.source.files.map((file: ChangeEntry) => file.name);
      this.instruction = '将内测版本的代码和发布说明统一改成 beta。';
    }
  }

  aboutToDisappear(): void {
    if (this.busy) this.desk.cancelRepair();
  }

  private toggle(list: string[], name: string): string[] {
    return list.includes(name) ? list.filter((item: string) => item !== name) : list.concat([name]);
  }

  private async generate(): Promise<void> {
    if (this.busy) return;
    this.note = '';
    this.scroll.scrollEdge(Edge.Top);
    this.busy = true;
    try {
      this.preview = await this.desk.suggestRepair(this.source, this.shared,
        this.preview ? this.followup : this.instruction, this.windows, this.preview, this.sendOpinion ? this.opinion : '');
      this.followup = '';
      this.accepted = [];
    } catch (err) {
      this.note = '未生成有效建议。请检查模型、最新回执和文件版本，或减少片段并说明期望行为。';
    } finally { this.busy = false; }
  }

  private apply(preview: RepairPreview): void {
    try {
      this.scroll.scrollEdge(Edge.Top);
      this.saved = this.desk.approveRepair(preview, this.accepted);
      this.note = '';
    } catch (err) {
      this.note = '未应用。请核对版本和最新回执，避免重复应用历史方案。';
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
  diff(name: string, before: string, after: string, choosing: boolean) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(name).layoutWeight(1).fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
        Text(choosing ? '发送' : '采用').fontSize(13).fontColor($r('app.color.wb_muted'))
        IBestSwitch({ value: choosing ? this.shared.includes(name) : this.accepted.includes(name), switchSize: 21, activeColor: $r('app.color.wb_action'),
          onChange: () => {
            if (choosing) {
              this.shared = this.toggle(this.shared, name);
              this.windows = this.windows.filter((w: SourceWindow) => w.name !== name);
            }
            else this.accepted = this.toggle(this.accepted, name);
          } })
      }.width('100%')
      Text(diffLines(before, '− ')).width('100%').padding(9).borderRadius(8).fontFamily('monospace')
        .fontSize(14).lineHeight(21).fontColor($r('app.color.wb_removed')).backgroundColor($r('app.color.wb_remove_bg')).copyOption(CopyOptions.InApp)
      Text(diffLines(after, '+ ')).width('100%').padding(9).borderRadius(8).fontFamily('monospace')
        .fontSize(14).lineHeight(21).fontColor($r('app.color.wb_added')).backgroundColor($r('app.color.wb_add_bg')).copyOption(CopyOptions.InApp)
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  granted(remove: boolean) {
    ForEach(this.windows, (view: SourceWindow) => {
      this.hint((view.editable ? '允许修订 · ' : '只读 · ') + view.name + ' · 行 ' + view.from + '–' + view.to)
      this.hint(view.content)
      if (remove) {
        IBestButton({ text: '移除窗口', plain: true, btnBorderRadius: 8, onBtnClick: () => {
          this.windows = this.windows.filter((w: SourceWindow) => w.name !== view.name);
        } })
      }
    })
  }

  @Builder
  form() {
    this.title(this.source.phase === 'demo' ? '离线修复示例' : this.source.phase === 'test' ? '单测失败' : '构建失败')
    if (this.source.station) {
      this.hint(this.source.station + '\nGit ' + this.source.head.slice(0, 12) + ' · 变更集 ' + this.source.changeId.slice(0, 12))
    }
    if (this.source.issues.length) {
      ForEach(this.source.issues, (issue: string) => { this.hint(issue) })
    } else { this.hint('未解析出定位信息，请补充脱敏后的排查结论。') }
    if (this.source.phase === 'demo') {
      this.hint(this.instruction)
      this.hint('模拟诊断与预设回复，仅操作本机会话副本。')
    } else {
      TextArea({ text: this.instruction, placeholder: '描述期望行为或补充已脱敏的错误信息，最多 600 字' })
        .height(100).maxLength(600).fontSize(15).backgroundColor($r('app.color.wb_soft')).fontColor($r('app.color.wb_text'))
        .onChange((value: string) => { this.instruction = value; })
      if (this.opinion) {
        Row({ space: 10 }) {
          Text('附上会审汇总').fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
          IBestSwitch({ value: this.sendOpinion, switchSize: 21, activeColor: $r('app.color.wb_action'),
            onChange: () => { this.sendOpinion = !this.sendOpinion; } })
        }.width('100%')
        this.hint(this.opinion)
      }
      this.hint('向 ' + this.desk.chat.model + '（' + this.desk.destination +
        '）发送诊断、输入和勾选的文件名及修改前后片段。授权窗口后还会发送窗口正文。每次生成请求 1 或 2 次，可能计费，不带主会话和记忆。')
    }
    IBestButton({ text: '定位与授权', btnBorderRadius: 8, plain: true, onBtnClick: () => { this.picking = true; } })
    this.granted(true)
    this.title('选择修复范围')
    ForEach(this.source.files, (file: ChangeEntry) => {
      this.diff(file.name, file.oldText, file.newText, true)
    })
    IBestButton({ text: '并行对比方案', plain: true, btnBorderRadius: 8, disabled: !this.shared.length,
      onBtnClick: () => { this.branching = true; } })
    IBestButton({ text: '生成修复建议', btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: !this.shared.length || !this.instruction.trim(), onBtnClick: () => { this.generate(); } })
  }

  @Builder
  review(preview: RepairPreview) {
    Text('逐项审阅 · ' + this.accepted.length + ' / ' + preview.edits.length)
      .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    if (this.source.phase !== 'demo') { this.hint(preview.instruction) }
    if (preview.opinion) { this.hint('本轮含会审汇总 · ' + preview.opinion) }
    this.hint('红色为当前片段，绿色为建议替换内容。只应用选中项，其余文件保持当前版本。')
    this.hint('草稿 ' + ((preview.trail?.length ?? 0) + 1) + ' / 3 · 累计 ' + (preview.requests ?? 1) + ' 次请求' +
      (preview.tokens ? ' · 已上报 ' + preview.tokens + ' Token' : ''))
    ForEach(preview.edits, (edit: ProjectEdit, i: number) => {
      this.diff(edit.name, edit.oldText, edit.newText, false)
      this.hint(preview.reasons[i])
    })
    Row({ space: 10 }) {
      IBestButton({ text: '放弃建议', btnBorderRadius: 8, plain: true, onBtnClick: () => {
        this.scroll.scrollEdge(Edge.Top);
        this.desk.discardRepair(preview);
        this.preview = undefined;
        this.note = '';
      } })
      IBestButton({ text: '应用选中项', btnBorderRadius: 8, color: $r('app.color.wb_action'),
        disabled: !this.accepted.length, onBtnClick: () => this.apply(preview) })
    }
    this.hint('应用后可在开发者工作区撤销本轮。工作站仍需单独审阅和复验。')
    if ((preview.trail?.length ?? 0) < 2 && preview.tokens < 8192 && this.source.phase !== 'demo') {
      this.title('继续修订')
      this.hint('向 ' + this.desk.chat.model + '（' + this.desk.destination + '）重发原范围、以下授权窗口及历次草稿，生成后需重新勾选。累计上报达到 8192 Token 后停止追加请求。')
      this.granted(false)
      TextArea({ text: this.followup, placeholder: '补充要求，例如保留兼容旧版本的分支' })
        .height(90).maxLength(600).onChange((value: string) => { this.followup = value; })
      IBestButton({ text: '发送补充要求', btnBorderRadius: 8, plain: true, disabled: !this.followup.trim(),
        onBtnClick: () => { this.generate(); } })
    }
  }

  @Builder
  result(revision: RevisionInfo) {
    this.title('已更新会话副本')
    this.hint('原始基线不变。新增 ' + revision.delta.length + ' 项修订。工作站复验记录需按变更集关联。')
    ForEach(revision.history, (id: string, i: number) => {
      Column({ space: 6 }) {
        this.title((i ? '第 ' + i + ' 轮修订' : '初次变更') + (i === revision.history.length - 1 ? ' · 当前' : ''))
        this.hint(id)
      }.padding(12).width('100%').alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
    this.hint(this.source.phase === 'demo' ? '示例未运行工作站测试。返回工作区可审阅撤销或导出变更集。' :
      '在远程 MCP 重新暂存，开发机核对原提交号后执行验证。查询结果并关联到原任务。')
    if (revision.group && revision.history.length < 4) {
      if (this.desk.autoRepairId) {
        this.hint('下一次关联回执时检查，10 分钟内有效。切换会话或转入后台会撤销。')
        IBestButton({ text: '撤销一次性授权', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.revokeNext() })
      } else if (this.next.length) {
        this.title('下一轮发送预览')
        this.hint('仅限本次变更集、原任务、工作站与 Git 提交。10 分钟内手动关联复验回执，若单测或构建失败，向 ' +
          this.desk.chat.model + '（' + this.desk.destination + '）发送新诊断、以下文件名、片段及要求。最多一次，可能计费。')
        ForEach(this.next, (entry: ChangeEntry) => {
          this.hint(entry.name)
          this.hint(diffLines(entry.oldText, '− '))
          this.hint(diffLines(entry.newText, '+ '))
        })
        TextArea({ text: this.requirement, placeholder: '如果复验仍然失败，希望模型如何修订？' })
          .height(96).maxLength(600).onChange((text: string) => { this.requirement = text; })
        this.hint('不重发授权窗口或会审汇总。只保存待审建议，不自动应用。切换会话或转入后台会撤销。')
        IBestButton({ text: '授权一次', btnBorderRadius: 8, plain: true, disabled: !this.requirement.trim(), onBtnClick: () => {
          try { this.desk.armNext(revision, this.next, this.requirement); this.note = ''; }
          catch (err) { this.note = '授权未生效，请确认文件版本、委派开关和当前任务。'; }
        } })
      } else {
        IBestButton({ text: '复验失败时生成建议', btnBorderRadius: 8, plain: true, onBtnClick: () => {
          try { this.next = this.desk.nextFragments(revision); }
          catch (err) { this.note = '版本已变化，请重新核对。'; }
        } })
      }
    }
    IBestButton({ text: '完成', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => this.back() })
  }

  build() {
    if (this.branching) {
      BranchPanel({ desk: this.desk, source: this.source, files: this.shared,
        back: () => { this.branching = false; },
        merged: (info: RevisionInfo) => { this.saved = info; this.branching = false; this.note = ''; } })
    } else { this.singleRepair() }
  }

  @Builder
  singleRepair() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => { if (this.picking) this.picking = false; else this.back(); } })
        Text('修复工作台').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        this.hint('第 ' + this.source.round + ' / 3 轮')
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { this.hint(this.note) }
      Scroll(this.scroll) {
        Column({ space: 12 }) {
          if (this.saved) { this.result(this.saved) }
          else if (this.picking) {
            SourcePicker({ desk: this.desk, source: this.source, selected: this.shared, grants: this.windows,
              update: (list: SourceWindow[]) => { this.windows = list; this.picking = false; } })
          } else if (this.busy) {
            this.hint('正在生成修复建议，返回可取消。')
            IBestButton({ text: '停止请求', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.cancelRepair() })
          } else if (this.preview) { this.review(this.preview) }
          else { this.form() }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 28 })
      }.layoutWeight(1).align(Alignment.Top)
    }.height('100%').width('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
