import { TraceTurn, TracePoint, elapsed } from './TraceModel';
import { ChatState } from '@codelably/harness-ui';
import { IBestIcon } from '@ibestservices/ibest-ui-v2';
import { Workspace } from './Workspace';

@ComponentV2
export struct ViewTabs {
  @Require @Param labels: string[];
  @Param active: number = 0;
  @Event selectTab: (index: number) => void = () => {};

  build() {
    Row({ space: 24 }) {
      ForEach(this.labels, (title: string, index: number) => {
        Text(title).fontSize(14).fontWeight(this.active === index ? FontWeight.Medium : FontWeight.Normal)
          .height(42).fontColor(this.active === index ? $r('app.color.wb_accent') : $r('app.color.wb_muted'))
          .border({ width: { bottom: 2 }, color: this.active === index ? $r('app.color.wb_action') : Color.Transparent })
          .accessibilitySelected(this.active === index).focusable(true).onClick(() => this.selectTab(index))
      }, (title: string) => title)
    }.width('100%').padding({ left: 4 }).border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
  }
}

@ComponentV2
export struct MenuAction {
  @Require @Param title: string;
  @Require @Param icon: string;
  @Param detail: string = '';
  @Event action: () => void = () => {};

  build() {
    Row({ space: 12 }) {
      IBestIcon({ name: this.icon, iconSize: 18, color: $r('app.color.wb_text') })
      Column({ space: 3 }) {
        Text(this.title).fontSize(15).fontColor($r('app.color.wb_text'))
        if (this.detail) {
          Text(this.detail).fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.detail) {
        IBestIcon({ name: 'arrow', iconSize: 14, color: $r('app.color.wb_muted') })
      }
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10, top: 7, bottom: 7 })
    .borderRadius(8).hoverEffect(HoverEffect.Auto).focusable(true).accessibilityGroup(true)
    .onClick(() => this.action())
  }
}

@ComponentV2
export struct SessionTrace {
  @Require @Param desk: Workspace;
  @Require @Param state: ChatState;
  @Local private rows: TraceTurn[] = [];
  @Local private active: string = '';
  @Local private error: boolean = false;
  @Local private longest: number = 1;
  @Local private limit: number = 12;

  aboutToAppear(): void { this.refresh(); }

  @Monitor('state.revision', 'state.running', 'state.session', 'state.awaiting')
  refresh(): void {
    try {
      this.rows = this.desk.trace();
      this.longest = this.rows.reduce((max: number, r: TraceTurn) => Math.max(max, r.duration), 1);
      this.error = false;
    } catch (err) {
      this.rows = [];
      this.error = true;
    }
  }

  @Builder
  entry(row: TraceTurn, index: number) {
    Column({ space: 9 }) {
      Row({ space: 8 }) {
        IBestIcon({ name: (this.active || this.rows[0]?.key) === row.key ? 'arrow-down' : 'arrow',
          iconSize: 14, color: $r('app.color.wb_muted') })
        Text(row.title + '  #' + row.first).fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1)
          .fontColor($r('app.color.wb_text'))
        Text(row.status).fontSize(13).fontColor(row.status === '未完成' ?
          $r('app.color.wb_danger') : $r('app.color.wb_accent'))
      }.width('100%')
      Text(elapsed(row.duration) + '   ·   ' + row.tools + ' 次工具请求   ·   ' +
        (row.tokens ? row.tokens + ' Token' : '用量未上报')).fontSize(13).fontColor($r('app.color.wb_muted'))
      if (row.duration >= 0) {
        Progress({ value: row.duration, total: this.longest,
          type: ProgressType.Linear }).color($r('app.color.wb_action')).width('100%').style({ strokeWidth: 4 })
      }
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.wb_soft'))
      .borderRadius(10).focusable(true).accessibilityGroup(true).onClick(() => {
        this.active = (this.active || this.rows[0]?.key) === row.key ? '-' : row.key;
      })
    if ((this.active || this.rows[0]?.key) === row.key) {
      Column() {
        ForEach(row.points, (point: TracePoint) => {
          Row({ space: 8 }) {
            Text('#' + point.seq).fontSize(12).fontColor($r('app.color.wb_muted')).width(42)
            Column({ space: 3 }) {
              Text(point.label).fontSize(14).fontColor(point.failed ? $r('app.color.wb_danger') : $r('app.color.wb_text'))
              if (point.detail) {
                Text(point.detail).fontSize(13).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text(point.offset < 0 ? '—' : '+' + elapsed(point.offset)).fontSize(12).fontColor($r('app.color.wb_muted'))
          }.width('100%').padding({ top: 10, bottom: 10 })
            .border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
        }, (point: TracePoint) => point.seq.toString())
      }.padding({ left: 8, right: 8 }).width('100%')
    }
  }

  build() {
    List({ space: 12 }) {
      ListItem() {
        Text(this.error ? '暂时无法读取轨迹' : this.rows.length ? '最新轮次在前 · 时间从该轮首个事件算起' : '还没有会话事件')
          .fontSize(13).fontColor($r('app.color.wb_muted')).padding({ top: 6 })
      }
      ForEach(this.rows.slice(0, this.limit), (row: TraceTurn, index: number) => {
        ListItem() { Column() { this.entry(row, index) }.width('100%') }
      }, (row: TraceTurn) => JSON.stringify(row))
      if (this.rows.length > this.limit) {
        ListItem() {
          Text('查看更早轮次').fontColor($r('app.color.wb_accent')).height(44)
            .onClick(() => { this.limit += 12; })
        }
      }
    }.width('100%').height('100%')
  }
}
