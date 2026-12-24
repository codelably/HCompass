import { IBestButton, IBestField, IBestFieldValueType } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { SummaryPin, SummaryPart, SummaryVersion, summaryPinStatus, summaryWarningCount } from '@codelably/harness';
import { SummaryView, Workspace } from './Workspace';

@ComponentV2
export struct SummaryReview {
  @Require @Param desk: Workspace;
  @Require @Param data: SummaryView;
  @Param source: SummaryPart | undefined = undefined;
  @Param version: SummaryVersion | undefined = undefined;
  @Event close: (changed: boolean, revised: boolean) => void = () => {};
  @Local private phrase: string = '';
  @Local private conflict: string = '';
  @Local private draft: string = '';
  @Local private note: string = '';
  @Local private editing: boolean = false;
  @Local private checking: boolean = false;
  @Local private remove: string = '';
  @Local private expanded: string = '';
  @Local private pins: SummaryPin[] = [];
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.pins = this.data.pins;
    this.draft = this.version?.text ?? '';
    if (this.source) {
      const line = this.original().trim().split(/[\r\n；。]/)[0];
      this.phrase = line.slice(0, 120).replace(/[\uD800-\uDBFF]$/, '');
    }
  }

  private original(): string {
    if (!this.source) return '';
    return (this.data.sources.get(this.source.seq) ?? '').slice(this.source.start, this.source.end);
  }

  private mark(): void {
    if (!this.source) return;
    try {
      this.desk.markSummary(this.data, this.source, this.phrase, this.conflict);
      this.close(true, false);
    } catch (err) {
      this.note = '请核对原文，避免重复要点或冲突词与要点重叠。每个会话最多 12 项。';
    }
  }

  private save(): void {
    const parent = this.version;
    if (!parent || !this.draft.trim() || this.draft.trim() === parent.text.trim() || this.draft.length > 4000) {
      this.note = '请修改摘要正文，长度为 1 至 4000 个码元。';
      return;
    }
    if (!this.checking) {
      this.note = '';
      this.checking = true;
      this.remove = '';
      this.scroll.scrollEdge(Edge.Top);
      return;
    }
    try {
      this.desk.reviseHistory(this.data, this.draft, true);
      this.close(true, true);
    } catch (err) { this.note = '修订未保存，请返回核对当前版本和要点。'; }
  }

  private back(): void {
    if (this.checking) { this.checking = false; return; }
    this.close(false, false);
  }

  private status(pin: SummaryPin): string {
    return summaryPinStatus(pin, this.version?.through ?? 0, this.draft);
  }

  private label(pin: SummaryPin): string {
    const state = this.status(pin);
    return state === 'pending' ? '尚未覆盖' : state === 'matched' ? '已找到' :
      state === 'missing' ? '未找到' : '疑似冲突';
  }

  private context(pin: SummaryPin): string {
    const value = this.data.sources.get(pin.source);
    if (!value) return '请回到会话查看原始消息 #' + pin.source;
    const start = Math.max(0, pin.start - 70);
    const end = Math.min(value.length, pin.start + pin.phrase.length + 70);
    return (start ? '…' : '') + value.slice(start, end).replace(/^[\uDC00-\uDFFF]|[\uD800-\uDBFF]$/g, '') +
      (end < value.length ? '…' : '');
  }

  @Builder
  hint(text: string) {
    Text(text).fontSize(14).lineHeight(21).width('100%').fontColor($r('app.color.wb_muted'))
  }

  @Builder
  content(text: string) {
    Text(text).fontSize(15).lineHeight(23).width('100%').fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
  }

  @Builder
  action(text: string, call: () => void) {
    IBestButton({ text, btnBorderRadius: 8, plain: true, buttonSize: 'small', color: $r('app.color.wb_action'), onBtnClick: call })
  }

  @Builder
  entry() {
    this.hint('从原文中选一段连续文字，例如版本编号、约束或待办。可编辑下方预填内容。')
    IBestField({ showLabel: false, value: this.phrase, placeholder: '要保留的原文', clearable: true,
      onChange: (value: IBestFieldValueType) => { this.phrase = value.toString(); } })
    this.hint('可选填需要提醒的冲突表述，例如「允许联网」。两项各限 120 个码元。')
    IBestField({ showLabel: false, value: this.conflict, placeholder: '冲突表述（可选）', clearable: true,
      onChange: (value: IBestFieldValueType) => { this.conflict = value.toString(); } })
    this.hint('要点仅在本机会话中核对，不会额外添加到模型请求。')
    Divider()
    this.hint('原始消息 #' + this.source?.seq)
    this.content(this.original())
  }

  @Builder
  card(pin: SummaryPin) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(this.label(pin)).fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor(this.status(pin) === 'missing' || this.status(pin) === 'conflict' ? $r('app.color.wb_danger') : $r('app.color.wb_accent'))
        Blank()
        this.action((this.expanded === pin.id ? '收起' : '原文') + ' #' + pin.source, () => {
          this.expanded = this.expanded === pin.id ? '' : pin.id;
        })
      }.width('100%')
      this.content(pin.phrase)
      if (pin.conflict) { this.hint('冲突表述 · ' + pin.conflict) }
      if (this.expanded === pin.id) {
        Divider()
        this.hint(this.context(pin))
        if (!this.editing) {
          if (this.remove === pin.id) {
            this.action('确认移除要点', () => {
              try {
                this.desk.unmarkSummary(this.data, pin.id);
                this.close(true, false);
              } catch (err) { this.note = '要点已变化，请重新打开。'; }
            })
          } else { this.action('移除要点', () => { this.remove = pin.id; }) }
        }
      }
      if (this.editing && !this.checking && this.status(pin) === 'missing') {
        this.action('补入草稿', () => {
          if (this.draft.length + pin.phrase.length + 1 > 4000) this.note = '请先缩短草稿。';
          else this.draft += '\n' + pin.phrase;
        })
      }
    }.width('100%').padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft')).alignItems(HorizontalAlign.Start)
  }

  @Builder
  review() {
    if (this.version) {
      Text((this.checking ? '待保存 · 基于 #' : '当前查看 #') + this.version.answer + '  ·  ' +
        summaryWarningCount(this.pins, this.version.through, this.draft) + ' 项待核对')
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      if (this.editing && !this.checking) {
        TextArea({ text: this.draft }).width('100%').height(178).maxLength(4000)
          .fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
          .onChange((v: string) => { this.draft = v; this.note = ''; })
      } else { this.content(this.draft) }
    }
    if (this.checking) {
      this.hint('确认后将新建并启用人工版本，后续请求可能使用这段文字。未解决的提示仍会保留。')
    } else {
      this.hint(this.pins.length ? '按文字匹配，忽略大小写和连续空白。改写、否定和转述请结合原文判断。' :
        '可在「核对原文」或版本依据中标记需要保留的内容。')
    }
    ForEach(this.pins, (pin: SummaryPin) => {
      this.card(pin)
    }, (pin: SummaryPin) => pin.id + this.status(pin) + (this.expanded === pin.id ? 'open' : '') +
      (this.remove === pin.id ? 'remove' : '') + (this.editing ? 'edit' : '') + (this.checking ? 'check' : ''))
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => this.back() })
        Text(this.source ? '标记要点' : this.checking ? '确认修订' : this.editing ? '人工修订' : '核对要点')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { Text(this.note).fontSize(14).fontColor($r('app.color.wb_danger')).width('100%') }
      Scroll(this.scroll) {
        Column({ space: 14 }) {
          if (this.source) { this.entry() }
          else { this.review() }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      if (this.source) {
        IBestButton({ text: '保存要点', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => this.mark() })
      } else if (this.version && this.version.answer === this.data.book.active) {
        IBestButton({ text: this.checking ? '保存并启用' : this.editing ? '核对修订稿' : '人工修订', btnBorderRadius: 8,
          color: $r('app.color.wb_action'), onBtnClick: () => {
            if (!this.editing) { this.editing = true; this.scroll.scrollEdge(Edge.Top); }
            else this.save();
          } })
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
