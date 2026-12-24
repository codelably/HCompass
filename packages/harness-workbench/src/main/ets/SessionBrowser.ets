import { IBestIcon } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton, SessionSummary } from '@codelably/harness-ui';
import { Workspace } from './Workspace';

interface Folder {
  key: string;
  title: string;
  sessions: SessionSummary[];
}

@ComponentV2
export struct SessionBrowser {
  @Require @Param desk: Workspace;
  @Param search: string = '';
  @Event choose: (id: string) => void = () => {};
  @Local private menu: string = '';
  @Local private edit: string = '';
  @Local private title: string = '';
  @Local private folder: string = '';
  @Local private message: string = '';
  @Local private dragSteps: number = 0;
  @Local private folded: string[] = [];

  @Computed
  get groups(): Folder[] {
    const pins: Folder = { key: 'top', title: '置顶', sessions: [] };
    const recent: Folder = { key: 'recent', title: '最近会话', sessions: [] };
    const groups: Folder[] = [pins];
    const matches = this.search.trim() ? this.desk.searchChats(this.search) : undefined;
    for (const row of this.desk.sessions) {
      if (matches && !matches.includes(row.id)) continue;
      if (row.pinned) pins.sessions.push(row);
      else if (!row.folder) recent.sessions.push(row);
      else {
        const key = 'group/' + row.folder;
        let group = groups.find((item: Folder) => item.key === key);
        if (!group) {
          group = { key, title: row.folder, sessions: [] };
          groups.push(group);
        }
        group.sessions.push(row);
      }
    }
    groups.push(recent);
    return groups.filter((item: Folder) => item.sessions.length > 0);
  }

  @Monitor('search', 'desk')
  closeMenu(): void {
    this.menu = '';
    this.edit = '';
    this.message = '';
  }

  private open(row: SessionSummary): void {
    const open = this.menu !== row.id;
    this.closeMenu();
    if (!open) return;
    this.menu = row.id;
    this.title = row.title;
    this.folder = row.folder ?? '';
  }

  private save(row: SessionSummary, pin: boolean): void {
    if (this.desk.organizeSession(row.id, this.title, this.folder, pin)) this.closeMenu();
    else this.message = '请检查名称或稍后重试';
  }

  @Builder
  option(text: string, command: () => void, danger: boolean = false) {
    Text(text).height(40).fontSize(13).textAlign(TextAlign.Center).layoutWeight(1)
      .fontColor(danger ? $r('app.color.wb_danger') : $r('app.color.wb_text'))
      .focusable(true).hoverEffect(HoverEffect.Auto).borderRadius(6).onClick(command)
  }

  private move(id: string, step: number): void {
    this.dragSteps = 0;
    if (this.desk.moveSession(id, step)) this.closeMenu();
    else this.message = '无法继续移动，请检查分组或稍后重试。';
  }

  @Builder
  actions(row: SessionSummary) {
    Column({ space: 4 }) {
      if (this.edit === 'rename') {
        TextInput({ text: this.title, placeholder: '会话名称' }).maxLength(80).fontSize(15)
          .onChange((v: string) => { this.title = v; })
        TextInput({ text: this.folder, placeholder: '分组名称，留空移回最近会话' }).maxLength(24).fontSize(14)
          .onChange((v: string) => { this.folder = v; })
        if (row.pinned) {
          Text('取消置顶后归入所填分组').fontSize(12).fontColor($r('app.color.wb_muted'))
        }
        Row() {
          this.option('取消', () => this.closeMenu())
          this.option('保存', () => this.save(row, !!row.pinned))
        }.width('100%')
      } else if (this.edit === 'remove') {
        Text('同时删除此会话的记录、副本和待办？').fontSize(14).lineHeight(20).fontColor($r('app.color.wb_text'))
        Row() {
          this.option('取消', () => this.closeMenu())
          this.option('确认删除', () => {
            this.desk.remove(row.id);
            if (this.desk.sessions.some((item: SessionSummary) => item.id === row.id)) this.message = '未能删除，请先核对未决操作';
            else this.closeMenu();
          }, true)
        }.width('100%')
      } else {
        Row() {
          this.option(row.pinned ? '取消置顶' : '置顶', () => this.save(row, !row.pinned))
          this.option('名称与分组', () => { this.edit = 'rename'; })
          this.option('删除', () => { this.edit = 'remove'; }, true)
        }.width('100%')
        if (!this.search.trim() && this.desk.sessions.length > 1) {
          Row() {
            this.option('上移', () => this.move(row.id, -1))
            this.option('下移', () => this.move(row.id, 1))
            this.option('按时间', () => this.move(row.id, 0))
          }.width('100%')
          Text(this.dragSteps ? '组内移动 ' + this.dragSteps + ' 位' : '上下拖动调整组内顺序').width('100%').height(34)
            .textAlign(TextAlign.Center).fontSize(12).fontColor($r('app.color.wb_accent'))
            .backgroundColor($r('app.color.wb_soft')).borderRadius(7)
            .priorityGesture(PanGesture({ direction: PanDirection.Vertical, distance: 6 })
              .onActionUpdate((e: GestureEvent) => { this.dragSteps = Math.round(e.offsetY / 44); })
              .onActionEnd(() => { if (this.dragSteps) this.move(row.id, this.dragSteps); })
              .onActionCancel(() => { this.dragSteps = 0; }))
        }
      }
      if (this.message) {
        Text(this.message).fontSize(13).fontColor($r('app.color.wb_danger'))
      }
    }.width('100%').padding(6).borderRadius(9).backgroundColor($r('app.color.wb_bg'))
      .border({ width: 0.5, color: $r('app.color.wb_border') })
  }

  @Builder
  session(row: SessionSummary) {
    Column() {
      Row() {
        Text(row.title).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontSize(14)
          .fontColor($r('app.color.wb_text')).layoutWeight(1).height(44).focusable(true)
          .onClick(() => { this.closeMenu(); this.choose(row.id); })
          .gesture(LongPressGesture().onAction(() => this.open(row)))
          .onMouse((event: MouseEvent) => {
            if (event.button === MouseButton.Right && event.action === MouseAction.Press) this.open(row);
          })
        HarnessIconButton({ icon: this.menu === row.id ? 'cross' : 'ellipsis', label: '会话操作 ' + row.title,
          tint: $r('app.color.wb_muted'), action: () => this.open(row) })
      }.width('100%').padding({ left: 12 }).borderRadius(8).hoverEffect(HoverEffect.Auto)
        .backgroundColor(row.id === this.desk.chat.session ? $r('app.color.wb_selected') : Color.Transparent)
      if (this.menu === row.id) { this.actions(row) }
    }.width('100%')
  }

  build() {
    List({ space: 2 }) {
      ForEach(this.groups, (group: Folder) => {
        ListItem() {
          Row({ space: 8 }) {
            IBestIcon({ name: this.folded.includes(group.key) ? 'arrow' : 'arrow-down', iconSize: 12,
              color: $r('app.color.wb_muted') })
            Text(group.title).fontSize(13).fontColor($r('app.color.wb_muted')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(group.sessions.length.toString()).fontSize(12).fontColor($r('app.color.wb_muted'))
          }.height(36).width('100%').padding({ left: 8, right: 16 }).focusable(true)
            .onClick(() => {
              this.closeMenu();
              this.folded = this.folded.includes(group.key) ?
                this.folded.filter((key: string) => key !== group.key) : this.folded.concat([group.key]);
            })
        }
        if (!this.folded.includes(group.key)) {
          ForEach(group.sessions, (row: SessionSummary) => {
            ListItem() { this.session(row) }
          }, (row: SessionSummary) => row.id)
        }
      }, (group: Folder) => JSON.stringify(group))
      if (!this.groups.length) {
        ListItem() {
          Text(this.search.trim() ? '没有匹配的会话' : '发送消息后，会话将保存在这里。')
            .fontSize(13).lineHeight(21).fontColor($r('app.color.wb_muted')).padding(10)
        }
      }
    }.width('100%').height('100%').enabled(this.desk.ready && !this.desk.chat.running)
  }
}
