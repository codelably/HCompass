import { pasteboard } from '@kit.BasicServicesKit';
import { transcriptRows } from './Timeline';
import { FrameCallback } from '@kit.ArkUI';
import { IBestButton, IBestField, IBestFieldValueType, IBestIcon, IBestLoading, IBestTag } from '@ibestservices/ibest-ui-v2';
import { LineSource, ChatLine, ChatState, HarnessMarkdown, ToolCard } from './Chat';

@ComponentV2
export struct ApprovalPanel {
  @Param token: string = '';
  @Param source: string = '';
  @Param values: string[] = [];
  @Event decide: (token: string, allow: boolean, items: string[]) => void = () => {};
  @Local private draft: string[] = [];

  aboutToAppear(): void { this.draft = this.values.slice(); }
  @Monitor('token')
  changed(): void { this.draft = this.values.slice(); }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        IBestIcon({ name: 'todo-list-o', color: $r('app.color.hh_accent'), iconSize: 22 })
        Text('确认保存待办').fontWeight(FontWeight.Bold).fontSize(16).fontColor($r('app.color.hh_text'))
        Blank()
        IBestTag({ text: '仅本次', color: $r('app.color.hh_tint'), textColor: $r('app.color.hh_accent') })
      }.width('100%')
      Text(this.source).fontSize(13).lineHeight(19).fontColor($r('app.color.hh_muted')).width('100%')
      Scroll() {
        Column({ space: 6 }) {
          ForEach(this.values, (item: string, index: number) => {
            IBestField({ value: this.draft[index] ?? item, label: (index + 1).toString(), labelWidth: 24,
              maxlength: 120, placeholder: '输入待办内容', clearable: true,
              onChange: (value: IBestFieldValueType) => {
                const next = this.draft.slice();
                next[index] = value.toString();
                this.draft = next;
              } })
          }, (item: string, i: number) => this.token + '-' + i)
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: 186 })
      Row({ space: 10 }) {
        IBestButton({ text: '拒绝', plain: true, color: $r('app.color.hh_accent'), btnBorderRadius: 8,
          btnWidth: '100%', btnHeight: 42, onBtnClick: () => this.decide(this.token, false, []) }).layoutWeight(1)
        IBestButton({ text: this.draft.join('\n') === this.values.join('\n') ? '确认保存' : '复核修改',
          type: 'primary', color: $r('app.color.hh_action'), btnBorderRadius: 8, btnWidth: '100%', btnHeight: 42,
          disabled: this.draft.some((s: string) => !s.trim()),
          onBtnClick: () => this.decide(this.token, true, this.draft.slice()) }).layoutWeight(2)
      }.width('100%')
    }.width('100%').padding(16).border({ width: 1, color: $r('app.color.hh_border') }).borderRadius(14)
      .backgroundColor($r('app.color.hh_bg'))
  }
}

@ComponentV2
struct LineItem {
  @Require @Param item: ChatLine;
  @Param allowActions: boolean = false;
  @Event edit: (id: string, again: boolean) => void = () => {};

  private async copyText(): Promise<void> {
    const prompt = this.getUIContext().getPromptAction();
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.item.text);
      const property = data.getProperty();
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      await pasteboard.getSystemPasteboard().setData(data);
      prompt.showToast({ message: '已复制到本机剪贴板' });
    } catch (err) {
      prompt.showToast({ message: '复制失败，请长按选择内容' });
    }
  }

  @Builder
  actions(again: boolean) {
    Row({ space: 4 }) {
      if (!again) { Blank() }
      Row({ space: 5 }) {
        IBestIcon({ name: 'description', iconSize: 15, color: $r('app.color.hh_muted') })
        Text('复制').fontSize(13).fontColor($r('app.color.hh_muted'))
      }.padding({ left: 8, right: 8 }).height(40).borderRadius(8).hoverEffect(HoverEffect.Auto)
        .accessibilityGroup(true).focusable(true).onClick(() => { this.copyText(); })
      if (this.allowActions && this.item.reusable !== false) {
        Row({ space: 5 }) {
          IBestIcon({ name: again ? 'replay' : 'edit', iconSize: 15, color: $r('app.color.hh_muted') })
          Text(again ? '再问一次' : '编辑').fontSize(13).fontColor($r('app.color.hh_muted'))
        }.padding({ left: 8, right: 8 }).height(40).borderRadius(8).hoverEffect(HoverEffect.Auto)
          .accessibilityGroup(true).focusable(true).onClick(() => this.edit(this.item.id, again))
      }
    }.width('100%')
  }
  @Local private expanded: boolean = false;
  build() {
    if (this.item.kind === 'user') {
      Column() {
        Row() {
          Blank()
          Text(this.item.text).fontColor($r('app.color.hh_text')).fontSize(15).lineHeight(23)
          .constraintSize({ maxWidth: '88%' }).padding({ left: 16, right: 16, top: 11, bottom: 11 })
          .backgroundColor($r('app.color.hh_tint')).borderRadius(16)
          .copyOption(CopyOptions.InApp)
        }.width('100%')
        this.actions(false)
      }.width('100%')
    } else if (this.item.kind === 'answer') {
      Column({ space: 10 }) {
        HarnessMarkdown({ content: this.item.text })
        this.actions(true)
      }.alignItems(HorizontalAlign.Start).width('100%')
    } else if (this.item.kind === 'status') {
      Text(this.item.text).fontSize(14).fontColor($r('app.color.hh_muted')).lineHeight(21)
    } else if ((this.item.steps?.length ?? 0) > 1) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          IBestIcon({ name: this.item.kind === 'saved' ? 'passed' : 'todo-list-o', iconSize: 16, color: $r('app.color.hh_muted') })
          Text(this.item.text).fontSize(14).lineHeight(21).fontColor($r('app.color.hh_text')).layoutWeight(1)
          Text((this.item.steps?.length ?? 0) + ' 条记录').fontSize(13).fontColor($r('app.color.hh_muted'))
          IBestIcon({ name: this.expanded ? 'arrow-up' : 'arrow-down', iconSize: 14, color: $r('app.color.hh_muted') })
        }.width('100%').constraintSize({ minHeight: 44 }).accessibilityGroup(true).focusable(true)
          .onClick(() => { this.getUIContext().animateTo({ duration: 160 }, () => { this.expanded = !this.expanded; }); })
        if (this.expanded) {
          ForEach(this.item.steps ?? [], (step: string, i: number) => {
            Text((i + 1) + '  ' + step).fontSize(14).lineHeight(21).fontColor($r('app.color.hh_muted')).width('100%')
          }, (step: string, i: number) => i.toString())
        }
      }.width('100%').padding({ bottom: 6 }).border({ width: { bottom: 0.5 }, color: $r('app.color.hh_border') })
    } else {
      ToolCard({ title: this.item.text, done: this.item.kind === 'saved' })
    }
  }
}

@ComponentV2
export struct HarnessTranscript {
  @Require @Param state: ChatState;
  @Param allowActions: boolean = false;
  @Param suspended: boolean = false;
  @Param focusLine: string = '';
  @Event edit: (id: string, again: boolean) => void = () => {};
  private scroll: Scroller = new Scroller();
  @Local private follow: boolean = true;

  private latest(): void {
    this.follow = true;
    this.getUIContext().postFrameCallback(new ScrollToEnd(this.scroll));
  }

  private rows: LineSource = new LineSource();

  aboutToAppear(): void {
    this.rows.replace(transcriptRows(this.state.feed));
    if (!this.locate()) this.latest();
  }

  private locate(): boolean {
    if (!this.focusLine) return false;
    for (let i = 0; i < this.rows.totalCount(); i++) {
      if (this.rows.getData(i).id !== this.focusLine) continue;
      this.follow = false;
      this.getUIContext().postFrameCallback(new ScrollToMessage(this.scroll, i));
      return true;
    }
    return false;
  }

  @Monitor('state.revision', 'state.live', 'state.session', 'focusLine')
  advance(m: IMonitor): void {
    if (m.dirty.includes('state.session')) this.follow = true;
    if (m.dirty.includes('state.session') || m.dirty.includes('state.revision')) {
      this.rows.replace(transcriptRows(this.state.feed));
    }
    if (this.locate()) return;
    if (m.dirty.includes('focusLine')) this.follow = true;
    if (this.follow) this.getUIContext().postFrameCallback(new ScrollToEnd(this.scroll));
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      List({ scroller: this.scroll, space: 18 }) {
        LazyForEach(this.rows, (item: ChatLine) => {
          ListItem() { LineItem({ item, allowActions: this.allowActions, edit: (id: string, again: boolean) => this.edit(id, again) }) }
            .border({ width: { left: this.focusLine === item.id ? 3 : 0 }, color: $r('app.color.hh_accent') })
        }, (item: ChatLine) => item.id)
        ListItem() {
          if (this.state.running && !this.state.awaiting && !this.suspended) {
            Column({ space: 8 }) {
              if (this.state.live) { HarnessMarkdown({ content: this.state.live }) }
              Row({ space: 8 }) {
              IBestLoading({ loadingColor: $r('app.color.hh_accent'), loadingSize: 18 })
                Text(this.state.live ? '正在生成' : '正在处理…').layoutWeight(1).fontSize(14).lineHeight(21)
                  .fontColor($r('app.color.hh_muted'))
              }.width('100%')
            }.width('100%')
          }
        }
      }.width('100%').height('100%').cachedCount(6).scrollBar(BarState.Auto)
        .onReachEnd(() => { this.follow = true; })
        .onDidScroll((offset: number) => { if (offset < -1) this.follow = false; })
      if (!this.follow) {
        IBestButton({ text: '回到最新', icon: 'arrow-down', plain: true, buttonSize: 'small',
          color: $r('app.color.hh_action'), btnBorderRadius: 16, onBtnClick: () => this.latest() })
          .margin({ bottom: 8 })
      }
    }.width('100%').height('100%')
  }
}

class ScrollToEnd extends FrameCallback {
  private scroller: Scroller;
  constructor(scroller: Scroller) { super(); this.scroller = scroller; }
  onFrame(frameTimeInNano: number): void { this.scroller.scrollEdge(Edge.Bottom); }
  onIdle(timeLeftInNano: number): void {}
}

class ScrollToMessage extends FrameCallback {
  private scroller: Scroller;
  private index: number;
  constructor(scroller: Scroller, index: number) { super(); this.scroller = scroller; this.index = index; }
  onFrame(frameTimeInNano: number): void { this.scroller.scrollToIndex(this.index, false, ScrollAlign.START); }
  onIdle(timeLeftInNano: number): void {}
}
