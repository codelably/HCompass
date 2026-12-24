import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { SourceWindow, issuePoint, relatedCopies } from './CodeScope';
import { RepairSource } from './Repair';
import { Workspace } from './Workspace';
import { ChangeEntry } from './SessionTools';

@ComponentV2
export struct SourcePicker {
  @Require @Param desk: Workspace;
  @Require @Param source: RepairSource;
  @Require @Param selected: string[];
  @Require @Param grants: SourceWindow[];
  @Event update: (list: SourceWindow[]) => void = () => {};
  @Local private current: SourceWindow | undefined = undefined;
  @Local private name: string = '';
  @Local private line: string = '1';
  @Local private note: string = '';
  @Local private editable: boolean = false;
  @Local private more: boolean = false;
  @Local private related: string[] = [];

  aboutToAppear(): void {
    const index = this.source.files.findIndex((file: ChangeEntry, i: number) => !!issuePoint(this.source.issues, i + 1));
    this.open(this.source.files[Math.max(index, 0)].name);
  }

  private open(name: string, line?: number): void {
    this.name = name;
    this.note = '';
    this.more = false;
    this.editable = false;
    this.current = undefined;
    const index = this.source.files.findIndex((file: ChangeEntry) => file.name === name);
    const point = issuePoint(this.source.issues, index + 1);
    const previous = this.grants.find((g: SourceWindow) => g.name === name);
    const fragment = this.source.files[index]?.newText;
    const text = this.desk.readDocument(name);
    const at = fragment ? text.indexOf(fragment) : -1;
    const fallback = at > 0 ? text.slice(0, at).split('\n').length : 1;
    this.line = String(line ?? previous?.line ?? point?.line ?? fallback);
    try {
      const view = this.desk.windowFor(name, Number(this.line), false);
      this.current = view;
      this.related = relatedCopies(view, this.desk.names);
      if (point && point.line === view.line) this.note = '诊断位置 · 第 ' + point.line + ' 行，第 ' + point.column + ' 列';
    } catch (err) { this.note = '无法定位，请核对行号。单行最多 1800 字符。'; }
  }

  private grant(view: SourceWindow): void {
    const list = this.grants.filter((g: SourceWindow) => g.name !== view.name);
    if (list.length >= 3) { this.note = '已选三份窗口，请先移除一份。'; return; }
    try {
      const next = this.desk.windowFor(view.name, view.line, this.editable && this.selected.includes(view.name));
      if (next.digest !== view.digest) throw new Error('Changed');
      this.update(list.concat([next]));
    } catch (err) { this.note = '副本已变化，请重新定位。'; }
  }

  @Builder
  choice(name: string) {
    Text(name + (this.related.includes(name) ? ' · 相对引用' : /(^|\/)oh-package\.json5$/.test(name) ? ' · 依赖清单' : ''))
      .fontSize(14).fontColor($r('app.color.wb_action')).padding(10).onClick(() => this.open(name))
  }

  build() {
    Column({ space: 10 }) {
      Text('定位与授权').fontWeight(FontWeight.Bold).fontSize(18).fontColor($r('app.color.wb_text'))
      Text('在本机查看前后各 3 行。仅明确加入的窗口会随本次修复发送，最多 3 个文件。')
        .fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted'))
      Text(this.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
      Row({ space: 8 }) {
        TextInput({ text: this.line, placeholder: '行号' }).type(InputType.Number).maxLength(5).layoutWeight(1)
          .onChange((value: string) => { if (this.line !== value) { this.line = value; this.current = undefined; this.note = ''; } })
        IBestButton({ text: '定位', plain: true, btnBorderRadius: 8, onBtnClick: () => this.open(this.name, Number(this.line)) })
        IBestButton({ text: '切换副本', plain: true, btnBorderRadius: 8, onBtnClick: () => { this.more = !this.more; } })
      }
      if (this.more) {
        ForEach(this.desk.names, (name: string) => { this.choice(name) })
      }
      if (this.note) { Text(this.note).fontSize(14).fontColor($r('app.color.wb_accent')) }
      if (this.current) {
        Column() {
          ForEach(this.current.content.split('\n'), (part: string, i: number) => {
            Text(String((this.current?.from ?? 1) + i) + '  ' + part).fontFamily('monospace')
              .fontSize(14).lineHeight(23).fontColor($r('app.color.wb_text')).width('100%').padding(5)
              .backgroundColor((this.current?.from ?? 1) + i === this.current?.line ? $r('app.color.wb_tint') : Color.Transparent)
          }, (part: string, i: number) => this.name + this.line + ':' + i + ':' + part)
        }.width('100%').borderRadius(10).clip(true).backgroundColor($r('app.color.wb_soft'))
        if (this.selected.includes(this.name)) {
          Row({ space: 8 }) {
            Text('允许建议修改窗口内其他代码').layoutWeight(1).fontSize(14).fontColor($r('app.color.wb_text'))
            IBestSwitch({ value: this.editable, switchSize: 21, activeColor: $r('app.color.wb_action'),
              onChange: () => { this.editable = !this.editable; } })
          }.width('100%')
        }
        IBestButton({ text: this.editable && this.selected.includes(this.name) ? '加入可修订窗口' : '加入只读窗口',
          btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => { if (this.current) this.grant(this.current); } })
        ForEach(this.related, (name: string) => { this.choice(name) })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}
