import { MergePanel } from './MergePanel';
import { BranchPanel } from './BranchPanel';
import { RepairPanel } from './RepairPanel';
import { RepairSource } from './Repair';
import { RevisionInfo, ChangeSet, ChangeEntry, compareChangeSet, DocumentText } from './SessionTools';
import { deviceInfo } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { IBestButton, IBestField, IBestFieldValueType, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { demoPatch, diffLines, PatchRecord, ProjectEdit, ProjectNode, projectNodes } from './Project';
import { exportDocument, ImportCandidate, ProjectPicker } from './ProjectPicker';
import { ReferenceHit } from './References';
import { Workspace } from './Workspace';

@ComponentV2
export struct PatchDiff {
  @Require @Param edits: ProjectEdit[];
  @Param reverse: boolean = false;

  build() {
    Column({ space: 10 }) {
      ForEach(this.edits, (item: ProjectEdit) => {
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(item.name).fontWeight(FontWeight.Medium).fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1)
            Text('−' + (this.reverse ? item.newText : item.oldText).split('\n').length)
              .fontSize(13).fontColor($r('app.color.wb_removed'))
            Text('+' + (this.reverse ? item.oldText : item.newText).split('\n').length)
              .fontSize(13).fontColor($r('app.color.wb_added'))
          }.width('100%').padding({ top: 6, bottom: 4 })
          Text(diffLines(this.reverse ? item.newText : item.oldText, '− ')).width('100%').padding(7)
            .fontFamily('monospace').fontSize(14).lineHeight(20).fontColor($r('app.color.wb_removed')).backgroundColor($r('app.color.wb_remove_bg')).borderRadius(6)
          Text(diffLines(this.reverse ? item.oldText : item.newText, '+ ')).width('100%').padding(7)
            .fontFamily('monospace').fontSize(14).lineHeight(20).fontColor($r('app.color.wb_added')).backgroundColor($r('app.color.wb_add_bg')).borderRadius(6)
        }.width('100%').alignItems(HorizontalAlign.Start)
      })
    }.width('100%')
  }
}

@ComponentV2
export struct ProjectPanel {
  @Require @Param desk: Workspace;
  @Event close: () => void = () => {};
  @Event preview: (path: string) => void = () => {};
  @Event chat: () => void = () => {};
  @Local private report: string = '';
  @Local private note: string = '';
  @Local private busy: boolean = false;
  @Local private selected: ImportCandidate[] = [];
  @Local private files: ImportCandidate[] = [];
  @Local private folded: string[] = [];
  @Local private search: string = '';
  @Local private hits: ReferenceHit[] = [];
  @Local private hasBranches: boolean = false;
  @Local private branches: boolean = false;
  @Local private repair: RepairSource | undefined = undefined;

  private exampleRepair(): void {
    try {
      if (!this.last) this.desk.prepareRepairDemo();
      this.last = this.desk.lastPatch();
      this.lineage = this.desk.currentRevision();
      this.repair = this.desk.repairSource('', this.desk.currentChangeId());
      this.note = '';
    } catch (err) { this.note = '请启用文件与只读命令，并在空白会话中准备修复示例。'; }
  }

  @Local private lineage: RevisionInfo | undefined = undefined;
  @Local private merging: boolean = false;
  @Local private last: PatchRecord | undefined = undefined;
  @Local private sharing: boolean = false;
  @Local private confirm: boolean = false;
  private picker: ProjectPicker = new ProjectPicker();
  private session: string = '';
  private delay: number = -1;
  private active: boolean = true;

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.hasBranches = this.desk.branchHistory().length > 0;
    this.last = this.desk.lastPatch();
    this.lineage = this.desk.currentRevision();
  }

  aboutToDisappear(): void { this.active = false; clearTimeout(this.delay); }

  @Local private incoming: ChangeSet | undefined = undefined;
  private incomingRaw: string = '';

  private async importChanges(): Promise<void> {
    if (this.busy || this.session !== this.desk.chat.session) return;
    this.busy = true;
    this.note = '';
    try {
      const reader = new ProjectPicker();
      const files = await reader.choose(this.getUIContext().getHostContext() as common.UIAbilityContext, false);
      if (!files.length) return;
      if (files.length !== 1 || !/\.json$/i.test(files[0].name)) throw new Error('Expected JSON');
      const docs = await reader.read(files);
      if (!this.active || this.session !== this.desk.chat.session) return;
      this.incomingRaw = docs[0].text;
      this.incoming = this.desk.previewChanges(this.incomingRaw);
      this.note = this.desk.changeStatus(this.incoming);
      this.report = '';
    } catch (err) { this.note = '无法读取变更集，请选择一个有效的 HCompass JSON 文件。'; }
    finally { this.busy = false; }
  }

  @Builder
  reviewChanges(change: ChangeSet) {
    this.hint('核对相对路径和片段。只有所有基线一致且目标摘要匹配，才会整组修改当前会话副本。')
    PatchDiff({ edits: change.files })
    Row({ space: 10 }) {
      this.action('取消', () => { this.incoming = undefined; this.incomingRaw = ''; this.note = ''; })
      this.action('确认应用变更集', () => {
        try {
          this.desk.applyChanges(this.session, this.incomingRaw);
          this.last = this.desk.lastPatch();
          this.lineage = this.desk.currentRevision();
          this.incoming = undefined;
          this.incomingRaw = '';
          this.search = '';
          this.hits = [];
          this.note = '已更新会话副本，可整组撤销。';
        } catch (err) {
          this.note = '未写入，请核对基线、片段和目标摘要。\n' + this.desk.changeStatus(change);
        }
      })
    }
  }

  private async share(record: PatchRecord, compare: boolean): Promise<void> {
    if (this.busy || this.session !== this.desk.chat.session) return;
    this.busy = true;
    this.note = '';
    try {
      const change = this.desk.exportPatch(record.operation);
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (compare) {
        const reader = new ProjectPicker();
        const items = await reader.choose(context, true);
        if (!items.length) { this.note = '未选择目录或没有可读取的文件。'; return; }
        const selected = items.filter((file: ImportCandidate) =>
          change.files.some((entry: ChangeEntry) => entry.name === file.name));
        const docs: DocumentText[] = selected.length ? await reader.read(selected) : [];
        if (this.active && this.session === this.desk.chat.session) {
          this.note = compareChangeSet(change, docs);
        }
      } else {
        const saved = await exportDocument(context, 'hcompass-changes.json', JSON.stringify(change, null, 2));
        this.note = saved ? '已导出变更集。' : '已取消保存。';
      }
    } catch (err) { this.note = '操作未完成，请检查文件权限及会话副本是否有后续修改。'; }
    finally { this.busy = false; this.sharing = false; }
  }

  private async pick(folder: boolean): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.note = '';
    this.picker = new ProjectPicker();
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const list = await this.picker.choose(context, folder);
      this.selected = [];
      this.files = list;
      if (!list.length) this.note = '未选择可用文件。请选取较小的 UTF-8 文本或源代码。';
      else if (this.picker.skipped) this.note = '部分项目已跳过或超出扫描上限，请核对下方列表。';
    } catch (err) { this.note = '无法访问所选内容，请尝试多选文件。'; }
    finally { this.busy = false; }
  }

  private async copy(): Promise<void> {
    if (this.busy || !this.selected.length) return;
    this.busy = true;
    try {
      const docs = await this.picker.read(this.selected);
      if (!this.active) return;
      this.desk.importProject(this.session, docs, undefined, this.picker.links);
      this.report = '';
      this.note = '已导入 ' + docs.length + ' 个文件。原件核对需重新选择。';
      this.resetPicker();
    } catch (err) { this.note = '导入未完成。请检查重名、剩余容量、文件大小和编码。'; }
    finally { this.busy = false; }
  }

  private resetPicker(): void {
    this.files = [];
    this.selected = [];
    this.picker = new ProjectPicker();
    this.search = '';
    this.hits = [];
    this.folded = [];
  }

  private demo(): void {
    try {
      if (!this.desk.filesEnabled) { this.note = '请先在文件与记忆中启用文件与只读命令。'; return; }
      if (this.desk.chat.draft.trim() || this.desk.references.length || this.desk.imageData) {
        this.note = '请先处理当前草稿和附件。'; return;
      }
      if (demoPatch.edits.every((edit: ProjectEdit) => !this.desk.names.includes(edit.name))) {
        this.desk.importProject(this.session, [
          { name: 'src/Release.ets', text: demoPatch.edits[0].oldText + '\n' },
          { name: 'docs/release.md', text: '# 发布说明\n\n' + demoPatch.edits[1].oldText + '\n' }
        ]);
      }
      if (!demoPatch.edits.every((edit: ProjectEdit) => this.desk.readDocument(edit.name).includes(edit.oldText))) {
        this.note = '示例文件已修改或同名，请先撤销或在新会话体验。'; return;
      }
      this.desk.chat.draft = '演示多文件修改';
      this.chat();
    } catch (err) { this.note = '示例导入失败，请检查工作区剩余容量。'; }
  }

  @Builder
  action(label: string, click: () => void) {
    IBestButton({ text: label, buttonSize: 'small', btnBorderRadius: 8, plain: true,
      disabled: this.busy, color: $r('app.color.wb_action'), onBtnClick: click })
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  candidates() {
    this.hint('勾选需要复制的文件，名称冲突时整组取消。可用名额 ' + (20 - this.desk.names.length))
    Row({ space: 10 }) {
      this.action('取消', () => { this.resetPicker(); this.note = ''; })
      IBestButton({ text: '导入所选 ' + this.selected.length, btnBorderRadius: 8, buttonSize: 'small',
        color: $r('app.color.wb_action'), disabled: this.busy || !this.selected.length,
        onBtnClick: () => this.copy() })
    }
    ForEach(this.files, (item: ImportCandidate) => {
      Row({ space: 10 }) {
        Text(item.name).layoutWeight(1).fontSize(15).fontColor($r('app.color.wb_text'))
        Text(this.selected.includes(item) ? '已选' : '选择').fontSize(14).fontColor($r('app.color.wb_accent'))
      }.width('100%').padding(13).borderRadius(9)
        .backgroundColor(this.selected.includes(item) ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
        .onClick(() => {
          if (this.busy) return;
          if (this.selected.includes(item)) this.selected = this.selected.filter((other: ImportCandidate) => other !== item);
          else if (this.selected.length + this.desk.names.length < 20) this.selected = this.selected.concat([item]);
          else this.note = '会话文件数已达上限。';
        })
    })
  }

  @Builder
  tree() {
    IBestField({ showLabel: false, value: this.search, placeholder: '跨文件搜索正文', leftIcon: 'search',
      hasBorder: false, clearable: true, onChange: (v: IBestFieldValueType) => {
        this.search = v.toString().slice(0, 100);
        this.hits = [];
        clearTimeout(this.delay);
        this.delay = setTimeout(() => {
          try { this.hits = this.desk.searchReferences(this.search, 'file'); }
          catch (err) { this.note = '无法检索当前文件。'; }
        }, 220);
      } }).borderRadius(9).clip(true)
    if (this.search.trim()) {
      if (!this.hits.length) { this.hint('没有匹配的文件片段') }
      ForEach(this.hits, (hit: ReferenceHit) => {
        Column({ space: 8 }) {
          Text(hit.label).fontSize(14).fontColor($r('app.color.wb_accent'))
          Text(hit.excerpt).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_text'))
        }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(9)
          .backgroundColor($r('app.color.wb_soft')).onClick(() => this.preview(hit.source))
      })
    } else {
      ForEach(projectNodes(this.desk.names, this.folded), (item: ProjectNode) => {
        Row({ space: 10 }) {
          IBestIcon({ name: item.folder ? (this.folded.includes(item.path) ? 'arrow' : 'arrow-down') : 'description',
            iconSize: 16, color: $r('app.color.wb_accent') })
          Text(item.label).fontSize(15).fontWeight(item.folder ? FontWeight.Bold : FontWeight.Normal)
            .fontColor($r('app.color.wb_text')).layoutWeight(1)
          if (!item.folder && item.label.includes('.')) {
            Text(item.label.split('.').pop()?.toUpperCase().slice(0, 8) ?? '').fontSize(12)
              .fontColor($r('app.color.wb_muted'))
          }
        }.padding({ left: 8 + Math.min(item.depth, 8) * 16, right: 8, top: 8, bottom: 8 })
          .width('100%').constraintSize({ minHeight: 44 }).borderRadius(8).hoverEffect(HoverEffect.Auto)
          .accessibilityGroup(true).accessibilityText(item.path).focusable(true).onClick(() => {
            if (!item.folder) { this.preview(item.path); return; }
            this.folded = this.folded.includes(item.path) ?
              this.folded.filter((key: string) => key !== item.path) : this.folded.concat([item.path]);
          })
      })
    }
  }

  @Builder
  undo(record: PatchRecord) {
    if (this.lineage) {
      this.hint('第 ' + ((this.lineage?.history.length ?? 1) - 1) + ' 轮修订 · 导出基于初始版本，撤销仅回退本轮')
      this.hint('当前变更集 ' + (this.lineage?.history.slice(-1)[0] ?? ''))
    } else if (!this.desk.destination && record.edits[0]?.name === 'src/Release.ets') {
      this.action('打开修复示例', () => this.exampleRepair())
    }
    this.hint('最近一组修改 · ' + record.edits.length + ' 个文件')
    if (this.sharing) {
      this.hint('将导出相对路径、修改前后片段和全文 SHA-256。请先核对敏感内容。')
      PatchDiff({ edits: record.edits })
      Row({ space: 8 }) {
        this.action('取消', () => { this.sharing = false; })
        this.action('保存 JSON', () => this.share(record, false))
      }
    } else if (!this.confirm) {
      Row({ space: 6 }) {
        this.action('审阅撤销', () => { this.confirm = true; })
        this.action('导出变更集', () => { this.sharing = true; this.note = ''; })
      }
      this.action('三方合并', () => { this.merging = true; })
      if (canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection') &&
        (deviceInfo.deviceType !== 'phone' || deviceInfo.sdkApiVersion >= 26)) {
        this.action('核对原目录', () => this.share(record, true))
      }
    } else {
      PatchDiff({ edits: this.lineage?.delta ?? record.edits, reverse: true })
      Row({ space: 10 }) {
        this.action('取消', () => { this.confirm = false; })
        this.action('确认整组撤销', () => {
          try {
            this.desk.undoPatch(record.operation);
            this.report = '';
            this.last = this.desk.lastPatch();
            this.lineage = this.desk.currentRevision();
            this.note = '已整组撤销。';
            this.search = '';
            this.hits = [];
          } catch (err) { this.note = '文件已有后续变更，整组未撤销。请先处理最新修改。'; }
          this.confirm = false;
        })
      }
    }
    Divider()
  }

  build() {
    if (this.branches) {
      BranchPanel({ desk: this.desk, back: () => { this.branches = false; }, merged: (info: RevisionInfo) => {
        this.last = this.desk.lastPatch();
        this.lineage = info;
        this.hits = [];
        this.report = '';
        this.branches = false;
        this.note = '方案已合并到会话副本，可审阅撤销或导出。';
      } })
    } else if (this.repair) {
      RepairPanel({ desk: this.desk, source: this.repair, back: () => {
        this.repair = undefined;
        this.hasBranches = this.desk.branchHistory().length > 0;
        this.last = this.desk.lastPatch();
        this.lineage = this.desk.currentRevision();
        this.hits = [];
        this.report = '';
      } })
    } else if (this.merging && this.last) {
      MergePanel({ desk: this.desk, record: this.last, back: () => { this.merging = false; } })
    } else { this.projectPage() }
  }

  @Builder
  projectPage() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回文件与记忆', action: () => { if (!this.busy) this.close(); } })
        Text('开发者工作区').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(this.desk.names.length + ' / 20').fontSize(13).fontColor($r('app.color.wb_muted'))
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { Text(this.note).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_accent')).width('100%') }
      Scroll() {
        Column({ space: 12 }) {
          if (this.incoming) {
            this.reviewChanges(this.incoming)
          } else if (this.files.length) {
            this.candidates()
          } else {
            this.hint('只修改会话副本。支持 UTF-8 文本与源代码，单个文件最多 64 KiB。导出时选择保存位置。')
            Row({ space: 10 }) {
              if (canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection') &&
                (deviceInfo.deviceType !== 'phone' || deviceInfo.sdkApiVersion >= 26)) {
                this.action('选择目录', () => this.pick(true))
              }
              this.action('多选文件', () => this.pick(false))
            }
            if (this.desk.names.length) {
              Row({ space: 8 }) {
                if (!this.sharing && !this.confirm) { this.action('导入变更集', () => this.importChanges()) }
                this.action(this.report ? '收起检查' : '检查副本', () => {
                  try { this.report = this.report ? '' : this.desk.diagnoseCopies(); }
                  catch (err) { this.note = '未能检查当前副本。'; }
                })
              }
              if (!this.sharing && !this.confirm && this.hasBranches) {
                this.action('方案记录', () => { this.branches = true; })
              }
              if (this.report) {
                Text(this.report).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text'))
                  .width('100%').padding(12).backgroundColor($r('app.color.wb_tint')).borderRadius(9)
                this.hint('检查待办标记、严格 JSON 格式和疑似合并冲突标记。仅供排查，仍需运行编译和测试。')
              }
            }
            if (this.last) { this.undo(this.last) }
            if (!this.desk.destination && !this.desk.selected && !this.last) {
              if (!this.desk.names.length) {
                this.action('准备修复示例', () => this.exampleRepair())
                this.hint('创建两份演示副本，模拟验证失败后逐项审阅修复建议。')
              }
              this.action('演示多文件修改', () => this.demo())
              this.hint('准备两份示例副本，发送草稿后可审阅发布渠道变更。')
            }
            this.tree()
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
