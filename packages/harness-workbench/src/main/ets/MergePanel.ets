import { deviceInfo } from '@kit.BasicServicesKit';
import { MergeDraft } from './CodeScope';
import { DocumentText } from './SessionTools';
import { ImportCandidate } from './ProjectPicker';
import { common } from '@kit.AbilityKit';
import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { PatchRecord, ProjectEdit, diffLines } from './Project';
import { ProjectPicker, exportDocument } from './ProjectPicker';
import { ChangeSet, ChangeEntry, changeIdOf } from './SessionTools';
import { threeWay } from './CodeScope';

@ComponentV2
export struct MergePanel {
  @Require @Param desk: Workspace;
  @Require @Param record: PatchRecord;
  @Event back: () => void = () => {};
  @Local private name: string = '';
  @Local private base: string = '';
  @Local private local: string = '';
  @Local private drafts: MergeDraft[] = [];
  @Local private latest: string = '';
  @Local private result: string = '';
  @Local private note: string = '';
  @Local private status: string = '';
  @Local private busy: boolean = false;
  @Local private preview: ChangeSet | undefined = undefined;

  aboutToAppear(): void { this.select(this.record.edits[0].name); }

  private select(name: string): void {
    if (this.busy || this.name === name) return;
    try {
      this.base = this.desk.mergeBase(this.record.operation, name);
      this.name = name;
      this.local = this.desk.readDocument(name);
      const draft = this.drafts.find((entry: MergeDraft) => entry.name === name);
      this.latest = draft?.incoming ?? '';
      this.result = draft?.result ?? '';
      this.note = '';
      this.status = draft ? this.describe(draft) : '';
      this.preview = undefined;
    } catch (err) { this.note = '当前版本不可用，请重新进入工作区。'; }
  }

  private describe(item: MergeDraft): string {
    return item.incoming === item.base ? '基线未变化' : item.incoming === item.local ? '最新文件已包含本地修改，请在开发机核对' :
      item.conflict ? '修改范围重叠，请手动填写合并结果' : '修改范围分离，请核对自动合并结果';
  }

  private badge(name: string): string {
    const item = this.drafts.find((d: MergeDraft) => d.name === name);
    if (!item) return '';
    if (item.base === item.incoming) return ' · 未变化';
    if (!item.result.trim() || item.result === item.incoming) return ' · 待处理';
    return item.conflict ? ' · 手动' : ' · 已合并';
  }

  private revise(value: string): void {
    if (this.result === value) return;
    this.result = value;
    this.drafts = this.drafts.map((item: MergeDraft): MergeDraft => item.name === this.name ?
      { name: item.name, incoming: item.incoming, base: item.base, local: item.local, result: value, conflict: item.conflict } : item);
  }

  private compare(files: DocumentText[]): void {
    const added: MergeDraft[] = files.map((file: DocumentText): MergeDraft => {
      const base = this.desk.mergeBase(this.record.operation, file.name);
      const local = this.desk.readDocument(file.name);
      const merge = threeWay(base, local, file.text);
      return { name: file.name, base, local, incoming: file.text, result: merge.result, conflict: merge.conflict };
    });
    this.drafts = this.drafts.filter((d: MergeDraft) => !added.some((a: MergeDraft) => a.name === d.name)).concat(added);
    const current = added.find((item: MergeDraft) => item.name === this.name);
    if (current) {
      this.latest = current.incoming;
      this.result = current.result;
      this.status = this.describe(current);
    }
    this.note = '';
    this.preview = undefined;
  }

  private async pick(directory: boolean = false): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const reader = new ProjectPicker();
      const files = await reader.choose(this.getUIContext().getHostContext() as common.UIAbilityContext, directory);
      if (!files.length) return;
      if (directory) {
        const matches = files.filter((file: ImportCandidate) => this.record.edits.some((e: ProjectEdit) => e.name === file.name));
        if (matches.length !== this.record.edits.length || new Set(matches.map((item: ImportCandidate) => item.name)).size !== matches.length) {
          throw new Error('Incomplete directory');
        }
        this.compare(await reader.read(matches));
        return;
      }
      if (files.length !== 1 || files[0].name !== this.name.split('/').pop()) throw new Error('Wrong file');
      const docs = await reader.read(files);
      this.compare([{ name: this.name, text: docs[0].text }]);
    } catch (err) { this.note = directory ? '目录未完整匹配变更集，请核对相对路径、扫描上限和文件大小。' : '请选择一份同名的 UTF-8 文件，最多 64 KiB。'; }
    finally { this.busy = false; }
  }

  private plan(): ChangeSet {
    return this.desk.mergeDrafts(this.record.operation, this.drafts);
  }

  private async save(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const plan = this.plan();
      if (!this.preview || changeIdOf(plan) !== changeIdOf(this.preview)) throw new Error('Changed');
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (await exportDocument(context, 'hcompass-merged.json', JSON.stringify(plan, null, 2))) {
        this.note = '已另存。请在新会话导入最新基线和变更集，重新验证。';
      }
    } catch (err) { this.note = '未能保存，请核对当前版本并重新预览。'; }
    finally { this.busy = false; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
  }

  @Builder
  block(title: string, body: string, section: number = 0) {
    Text(title).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
    Text(section === 1 ? this.base : section === 2 ? this.local : section === 3 ? this.latest : body).fontFamily('monospace').fontSize(14).lineHeight(21).width('100%')
      .backgroundColor($r('app.color.wb_soft')).padding(10).borderRadius(9).fontColor($r('app.color.wb_text'))
      .copyOption(CopyOptions.InApp)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回工作区', action: () => { if (!this.busy) this.back(); } })
        Text('三方合并').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { Text(this.note).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted')) }
      Scroll() {
        Column({ space: 10 }) {
          if (!this.name) {
            this.hint('请返回文件与记忆，确认已开启文件与只读命令。')
          } else if (this.preview) {
            this.hint('请核对新变更集。未载入的文件沿用原基线和修改，保存不会更改本会话或原目录。')
            this.hint(changeIdOf(this.preview))
            ForEach(this.preview.files, (file: ChangeEntry) => {
              this.block(file.name, diffLines(file.oldText, '− ') + '\n' + diffLines(file.newText, '+ '))
            })
            Row({ space: 10 }) {
              IBestButton({ text: '返回编辑', btnBorderRadius: 8, plain: true, onBtnClick: () => { this.preview = undefined; } })
              IBestButton({ text: '另存 JSON', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => this.save() })
            }
          } else {
            this.hint('逐个载入同名文件。切换保留草稿，重新载入会覆盖对应草稿。未载入的文件沿用原基线。')
            ForEach(this.record.edits, (edit: ProjectEdit) => {
              Text((edit.name === this.name ? '✓  ' : '    ') + edit.name + this.badge(edit.name)).fontSize(15).padding(6)
                .fontColor($r('app.color.wb_action')).onClick(() => this.select(edit.name))
            })
            if (canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection') &&
              (deviceInfo.deviceType !== 'phone' || deviceInfo.sdkApiVersion >= 26)) {
              IBestButton({ text: '按目录载入整组', btnBorderRadius: 8, plain: true, disabled: this.busy, onBtnClick: () => this.pick(true) })
            }
            Row({ space: 8 }) {
              IBestButton({ text: '载入最新文件', btnBorderRadius: 8, plain: true, onBtnClick: () => this.pick() })
              if (!this.desk.destination && this.name === 'src/Release.ets' && this.base.startsWith('// 渠道配置')) {
                IBestButton({ text: this.latest.includes('新版') ? '模拟重叠修改' : '模拟基线变化', btnBorderRadius: 8, plain: true, onBtnClick: () => {
                  this.compare([{ name: this.name, text: this.latest.includes('新版') ? this.base.replace('preview', 'candidate') :
                    this.base.replace('渠道配置', '新版渠道配置') }]);
                } })
              } else if (!this.desk.destination && this.name === 'docs/release.md' && this.base.startsWith('发布渠道：preview')) {
                IBestButton({ text: '模拟文档变化', btnBorderRadius: 8, plain: true, onBtnClick: () => {
                  this.compare([{ name: this.name, text: '# 发布说明\n' + this.base }]);
                } })
              }
            }
            if (this.status) {
              Text(this.status).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_accent'))
            }
            this.block('共同基线', '', 1)
            this.block('会话副本', '', 2)
            if (this.latest) {
              this.block('最新文件', '', 3)
              Text('合并结果').fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
              TextArea({ text: this.result, placeholder: '请输入合并后的完整文件' }).height(145)
                .fontSize(14).fontFamily('monospace').onChange((value: string) => this.revise(value))
            }
            if (this.drafts.length) {
              IBestButton({ text: '预览合并变更集', btnBorderRadius: 8, color: $r('app.color.wb_action'),
                disabled: this.busy,
                onBtnClick: () => {
                  try { this.preview = this.plan(); this.note = ''; }
                  catch (err) { this.note = '请检查整组待处理项、冲突标记、版本和替换范围，至少要有一份新基线。'; }
                } })
            }
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 28 })
      }.layoutWeight(1).align(Alignment.Top)
    }.height('100%').width('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
