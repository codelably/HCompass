import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { SummaryReview } from './SummaryReview';
import { summaryWarningCount, SummarySection, SummaryPart, SummaryVersion } from '@codelably/harness';
import { SummaryView, Workspace } from './Workspace';

@ComponentV2
export struct SummaryPanel {
  @Require @Param desk: Workspace;
  @Event close: () => void = () => {};
  @Local private audit: boolean = false;
  @Local private origin?: SummaryPart;
  @Local private target?: SummaryVersion;
  @Local private view?: SummaryView;
  @Local private note: string = '';
  @Local private rounds: number = 6;
  @Local private selected: number = -1;
  @Local private section: number = 0;
  @Local private page: number = 0;
  @Local private confirm: number = -1;
  @Local private preview: boolean = false;
  @Local private compare: boolean = false;
  @Local private busy: boolean = false;
  private session: string = '';
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.refresh();
  }

  private refresh(): void {
    this.confirm = -1;
    this.preview = false;
    this.section = 0;
    this.compare = false;
    this.selected = -1;
    this.page = 0;
    try {
      this.view = this.desk.summaryView(this.session, this.rounds);
    } catch (err) {
      this.view = undefined;
      this.note = '请返回会话，核对待处理操作后重新打开。';
    }
  }

  private examine(version?: SummaryVersion, part?: SummaryPart): void {
    this.target = version;
    this.origin = part;
    this.audit = true;
  }

  private finishReview(changed: boolean, revised: boolean): void {
    this.audit = false;
    this.target = undefined;
    this.origin = undefined;
    this.note = '';
    if (!changed) return;
    if (revised) {
      this.refresh();
      if (this.view) this.open(this.view.book.versions.length - 1);
      this.note = '已启用人工修订，原版本仍可恢复。';
      return;
    }
    try { this.view = this.desk.summaryView(this.session, this.rounds); }
    catch (err) { this.refresh(); }
  }

  private open(index: number): void {
    this.selected = index;
    this.preview = index === -1;
    this.section = 0;
    this.confirm = -1;
    this.compare = false;
    this.note = '';
    this.scroll.scrollEdge(Edge.Top);
  }

  private back(): void {
    if (this.busy) return;
    if (this.confirm >= 0) this.confirm = -1;
    else if (this.preview || this.selected >= 0) {
      this.preview = false;
      this.selected = -1;
      this.scroll.scrollEdge(Edge.Top);
    } else this.close();
  }

  private async generate(): Promise<void> {
    if (this.busy || !this.view) return;
    this.busy = true;
    this.note = '';
    try {
      await this.desk.compressHistory(this.view);
      this.refresh();
      if (this.view) {
        this.open(this.view.book.versions.length - 1);
        this.note = '新摘要已生效，原文保留在本机。';
      }
    } catch (err) {
      this.refresh();
      this.note = '未完成分段摘要。请核对会话与模型状态后再试。';
    } finally { this.busy = false; }
  }

  private restore(): void {
    if (!this.view || this.confirm < 0) return;
    try {
      this.desk.restoreHistory(this.view, this.confirm);
      this.note = this.confirm === 0 ? '已恢复原始对话。' : '已恢复摘要 #' + this.confirm + '。';
      this.refresh();
    } catch (err) {
      this.refresh();
      this.note = '会话已变化，请重新核对后再恢复。';
    }
  }

  private evidencePages(version: SummaryVersion): SummarySection[] {
    if (version.mode === 'segments' || !version.sections.length || version.sections.length > 1) return version.sections;
    const parts = version.sections[0].parts;
    const pages: SummarySection[] = [];
    for (let i = 0; i < parts.length; i += 12) pages.push({ parts: parts.slice(i, i + 12), note: '' });
    return pages;
  }

  private current(): SummaryVersion | undefined {
    const active = this.view?.book.active;
    return this.view?.book.versions.find((item: SummaryVersion) => item.answer === active);
  }

  private mode(version: SummaryVersion): string {
    if (version.mode === 'manual') return '人工修订';
    return version.mode === 'segments' ? '分段摘要' : version.mode === 'window' ? '窗口摘要' : '早期摘要';
  }

  @Builder
  hint(value: string) {
    Text(value).width('100%').fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  title(value: string) {
    Text(value).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  action(value: string, click: () => void) {
    IBestButton({ text: value, buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_action'),
      onBtnClick: click })
  }

  @Builder
  content(value: string) {
    Text(value).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).width('100%')
      .copyOption(CopyOptions.InApp)
  }

  @Builder
  header(data: SummaryView) {
    Column({ space: 10 }) {
      this.title(data.book.active ? '当前摘要 #' + data.book.active : '当前使用原始对话')
      if (this.current()) {
        Text(this.current()?.text ?? '').fontSize(15).lineHeight(23).maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.wb_text'))
      }
      if (data.plan.calls) {
        this.hint('待整理 ' + data.plan.covered + ' 轮新对话' + (data.plan.base ? '，同时带入当前摘要' : '') +
          '。本批分 ' + data.plan.sections.length + ' 段，共 ' + data.plan.calls + ' 次' +
          (this.desk.destination ? '模型请求。' : '本地处理。'))
        Row({ space: 8 }) {
          this.action(this.rounds === 6 ? '改为逐轮分段' : '改为每段 6 轮', () => {
            this.rounds = this.rounds === 6 ? 1 : 6;
            this.refresh();
          })
          Blank()
          IBestButton({ text: '核对原文', buttonSize: 'small', color: $r('app.color.wb_action'), btnBorderRadius: 8,
            onBtnClick: () => this.open(-1) })
        }.width('100%')
      } else { this.hint('暂无新的完整对话。可先在会话里发送一条消息。') }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).borderRadius(9).backgroundColor($r('app.color.wb_tint'))
  }

  @Builder
  overview(data: SummaryView) {
    this.header(data)
    if (data.pins.length || data.book.active) {
      Row({ space: 8 }) {
        Text('已标记 ' + data.pins.length + ' 项' + (this.current() ? ' · 待核对 ' +
          summaryWarningCount(data.pins, this.current()?.through ?? 0, this.current()?.text ?? '') + ' 项' : ''))
          .fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1)
        this.action('核对要点', () => this.examine(this.current()))
      }.width('100%')
    }
    this.hint(this.desk.destination ? '分段摘要可读取已被历史预算省略的原文。核对后才会向当前模型发送。' :
      '本地演示按规则摘录，不联网。可体验分段合并、查看依据和恢复。')
    Row({ space: 8 }) {
      this.title('版本记录 · ' + data.book.versions.length)
      Blank()
      if (data.book.active) { this.action('恢复原始对话', () => { this.confirm = 0; }) }
    }.width('100%')
    ForEach(data.book.versions.slice().reverse().slice(this.page * 6, this.page * 6 + 6), (v: SummaryVersion) => {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          this.title(this.mode(v) + ' #' + v.answer)
          if (v.answer === data.book.active) { Text('生效中').fontColor($r('app.color.wb_accent')).fontSize(13) }
          Blank()
          this.action('查看', () => this.open(data.book.versions.indexOf(v)))
        }.width('100%')
        Text(v.text).maxLines(2).fontSize(15).lineHeight(22).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.wb_text'))
      }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    }, (v: SummaryVersion) => v.answer.toString())
    Row({ space: 12 }) {
      if (this.page > 0) { this.action('较新版本', () => { this.page--; }) }
      if (data.book.versions.length > (this.page + 1) * 6) { this.action('更早版本', () => { this.page++; }) }
    }
  }

  @Builder
  evidence(groups: SummarySection[], data: SummaryView) {
    Row({ space: 10 }) {
      this.title('依据 ' + (this.section + 1) + ' / ' + groups.length)
      Blank()
      if (this.section > 0) { this.action('上一段', () => { this.section--; }) }
      if (this.section + 1 < groups.length) { this.action('下一段', () => { this.section++; }) }
    }.width('100%')
    if (groups[this.section].note) {
      this.title('分段结果')
      this.content(groups[this.section].note)
    }
    ForEach(groups[this.section].parts, (part: SummaryPart) => {
      Column({ space: 6 }) {
        this.hint((part.summary ? '上版摘要 · ' : '') + (part.assistant ? '助手' : '用户') + ' #' + part.seq +
          (part.excerpt ? ' · 窗口摘录' : '') + (part.start || part.end < (data.sources.get(part.seq)?.length ?? 0) ?
          ' · ' + (part.start + 1) + '–' + part.end : ''))
        this.content((data.sources.get(part.seq) ?? '').slice(part.start, part.end))
        if (!part.summary) { this.action('标记要点', () => this.examine(undefined, part)) }
      }.width('100%').padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    }, (p: SummaryPart) => p.seq + '-' + p.start)
  }

  @Builder
  review(data: SummaryView) {
    this.title('核对分段原文')
    this.hint('将处理下列全部 ' + data.plan.sections.length + ' 段，共 ' + data.plan.calls + ' 次' +
      (this.desk.destination ? '模型请求，可能产生费用。' : '本地处理。') + '成功后自动启用新摘要，不调用工具。')
    if (this.desk.destination) {
      this.content(this.desk.chat.model + ' · ' + this.desk.destination)
      this.hint('可包含平时被裁剪的历史和已发送的引用。请逐段核对后再继续。')
    }
    if (data.plan.remaining) { this.hint('另有 ' + data.plan.remaining + ' 轮暂不处理，仍保留在后续历史里。') }
    this.evidence(data.plan.sections, data)
  }

  @Builder
  details(v: SummaryVersion, data: SummaryView) {
    this.title(this.mode(v) + ' #' + v.answer + (v.answer === data.book.active ? ' · 生效中' : ''))
    if (v.mode === 'manual') { this.hint('基于 #' + v.parent + ' · 沿用原版依据，修订内容由人工填写') }
    else { this.hint('共 ' + v.calls + ' 次处理 · ' + (v.tokens ? '已上报 ' + v.tokens + ' Token' : '无用量上报')) }
    this.content(v.text)
    this.action('核对要点 · ' + summaryWarningCount(data.pins, v.through, v.text) + ' 项待核对', () => this.examine(v))
    if (v.answer !== data.book.active) {
      Row({ space: 10 }) {
        if (data.book.active) {
          this.action(this.compare ? '收起对照' : '对照当前', () => { this.compare = !this.compare; })
        }
        this.action('恢复此版本', () => { this.confirm = v.answer; })
      }
      if (this.compare) {
        this.title('当前摘要 #' + data.book.active)
        this.content(this.current()?.text ?? '')
      }
    }
    Divider()
    if (v.sections.length && v.sections[0].parts.length) { this.evidence(this.evidencePages(v), data) }
    else { this.hint('早期版本未记录实际发送的摘录范围，请在原会话中核对。') }
  }

  @Builder
  body(data: SummaryView) {
    if (this.confirm >= 0) {
      this.title(this.confirm ? '恢复摘要 #' + this.confirm + '？' : '恢复原始对话？')
      this.hint('仅改变后续请求使用的历史。版本记录和后续普通对话均保留，仍按预算裁剪。本次操作不请求模型。')
      this.hint('恢复后，之前省略的内容可能重新带入下一次请求。发送前请核对本轮上下文。')
      IBestButton({ text: '确认恢复', color: $r('app.color.wb_action'), btnBorderRadius: 8, onBtnClick: () => this.restore() })
    } else if (this.preview) { this.review(data) }
    else if (this.selected >= 0) { this.details(data.book.versions[this.selected], data) }
    else { this.overview(data) }
  }

  build() {
    if (this.audit && this.view) {
      SummaryReview({ desk: this.desk, data: this.view, source: this.origin, version: this.target,
        close: (changed: boolean, revised: boolean) => this.finishReview(changed, revised) })
    } else { this.mainPage() }
  }

  @Builder
  mainPage() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => this.back() })
        Text('分段摘要与版本').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { Text(this.note).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_accent')).width('100%') }
      if (this.desk.turnBudget) {
        this.hint('请先在本轮上下文恢复默认预算，再生成或切换摘要。')
      } else if (this.busy) {
        Text(this.desk.progress).fontSize(16).fontColor($r('app.color.wb_text'))
        this.action('停止生成', () => this.desk.cancel())
      } else if (this.view) {
        Scroll(this.scroll) {
          Column({ space: 14 }) {
            ForEach([this.view], (data: SummaryView) => { this.body(data) },
              (data: SummaryView) => [data.book.seq, data.pins.length, this.rounds, this.selected, this.section, this.page,
                this.confirm, this.preview ? 1 : 0, this.compare ? 1 : 0].join('-'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 24 })
        }.layoutWeight(1).width('100%').align(Alignment.Top)
        if (this.preview) {
          IBestButton({ text: this.desk.destination ? '确认发送并生成' : '本地生成摘要', btnBorderRadius: 8,
            color: $r('app.color.wb_action'), onBtnClick: () => this.generate() })
        }
      }
    }.height('100%').width('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
