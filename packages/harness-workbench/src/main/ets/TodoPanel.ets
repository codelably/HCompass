import { IBestButton, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ProgressItem, TodoChange } from '@codelably/harness';
import { Workspace } from './Workspace';

@ComponentV2
export struct TodoPanel {
  @Require @Param desk: Workspace;
  @Event close: () => void = () => {};
  @Local private editing: boolean = false;
  @Local private text: string = '';
  @Local private change: TodoChange | undefined = undefined;
  @Local private message: string = '';
  private session: string = '';
  private version: number = 0;

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.desk.reloadTodos();
  }

  private edit(): void {
    this.text = this.desk.todos.items.map((item: ProgressItem) => item.title).join('\n');
    this.version = this.desk.todos.version;
    this.editing = true;
    this.message = '';
    this.change = undefined;
    this.desk.todoNotice = '';
  }

  private inspect(): void {
    try {
      this.desk.reloadTodos();
      this.message = this.version !== this.desk.todos.version ? '清单已变化，以下差异按最新版本计算。' : '';
      this.version = this.desk.todos.version;
      this.change = this.desk.previewTodos(this.text);
      this.desk.todoNotice = '';
    } catch (e) {
      this.change = undefined;
      this.message = '请检查输入。最多 250 条，每条 120 字。';
    }
  }

  private apply(): void {
    if (!this.change) return;
    if (this.desk.replaceTodos(this.session, this.version, this.text, this.change)) this.editing = false;
    this.change = undefined;
    this.message = '';
  }

  @Builder
  details(value: TodoChange) {
    Column({ space: 10 }) {
      Text('保留 ' + value.retained + ' 条 · 新增 ' + value.added.length + ' 条 · 移除 ' + value.removed.length + ' 条')
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      ForEach(value.removed, (title: string) => {
        Text('移除 · ' + title).fontSize(14).fontColor($r('app.color.wb_danger'))
      })
      ForEach(value.added, (title: string) => {
        Text('新增 · ' + title).fontSize(14).fontColor($r('app.color.wb_accent'))
      })
      if (value.board.version === this.version) {
        Text('清单没有变化').fontSize(14).fontColor($r('app.color.wb_muted'))
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(12).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  item(row: ProgressItem) {
    Row({ space: 12 }) {
      IBestIcon({ name: row.done ? 'checked' : 'circle', iconSize: 22,
        color: row.done ? $r('app.color.wb_accent') : $r('app.color.wb_muted') })
      Text(row.title).layoutWeight(1).fontSize(16).lineHeight(23)
        .decoration({ type: row.done ? TextDecorationType.LineThrough : TextDecorationType.None })
        .fontColor(row.done ? $r('app.color.wb_muted') : $r('app.color.wb_text'))
      Text(row.done ? '已完成' : '待办').fontSize(13).fontColor($r('app.color.wb_muted'))
    }.width('100%').padding({ top: 16, bottom: 16 }).focusable(true).accessibilityGroup(true)
      .onClick(() => { this.desk.toggleTodo(this.session, row); })
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 6 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.editing) { this.editing = false; this.message = ''; } else this.close();
        } })
        Text(this.editing ? '整理待办' : '本次会话的待办').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (!this.editing) {
          IBestButton({ text: '整理清单', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            color: $r('app.color.wb_accent'), onBtnClick: () => this.edit() })
        }
      }.height(52).width('100%')
      if (this.desk.todoNotice || this.message) {
        Text(this.desk.todoNotice || this.message).fontSize(14).fontColor($r('app.color.wb_danger'))
      }
      if (this.editing) {
        Scroll() {
          Column({ space: 12 }) {
            Text('每行一条。同名项保留完成状态，改名视为新增。只修改本机清单。')
              .fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted'))
            TextArea({ text: this.text, placeholder: '输入待办，每行一条' }).height(190)
              .fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
              .onChange((v: string) => { this.text = v; this.change = undefined; this.message = ''; })
            if (this.change) { this.details(this.change) }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).align(Alignment.Top)
        IBestButton({ text: this.change ? '确认替换' : '预览差异', btnWidth: '100%', btnBorderRadius: 9,
          disabled: this.change?.board.version === this.version, color: $r('app.color.wb_action'),
          onBtnClick: () => { if (this.change) this.apply(); else this.inspect(); } })
      } else {
        Text('已完成 ' + this.desk.todos.items.filter((row: ProgressItem) => row.done).length + ' / ' +
          this.desk.todos.items.length + '  ·  点按切换状态').fontSize(14).fontColor($r('app.color.wb_muted'))
        List() {
          ForEach(this.desk.todos.items, (row: ProgressItem) => {
            ListItem() { this.item(row) }
          }, (row: ProgressItem) => row.id + '-' + this.desk.todos.version)
        }.layoutWeight(1).width('100%').divider({ strokeWidth: 0.5, color: $r('app.color.wb_border') })
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, bottom: 16 })
  }
}
