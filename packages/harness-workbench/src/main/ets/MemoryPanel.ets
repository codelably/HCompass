import { IBestButton, IBestField, IBestFieldValueType } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { MemoryCard, memoryTypes } from './MemoryBook';

@ComponentV2
export struct MemoryPanel {
  @Require @Param desk: Workspace;
  @Event close: () => void = () => {};
  @Event chat: () => void = () => {};
  @Local private cards: MemoryCard[] = [];
  @Local private proposals: MemoryCard[] = [];
  @Local private current?: MemoryCard;
  @Local private category: string = '偏好';
  @Local private content: string = '';
  @Local private status: string = '';
  @Local private note: string = '';
  @Local private query: string = '';
  @Local private limit: number = 6;
  @Local private deleting: boolean = false;
  private session: string = '';
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.reload();
  }

  private reload(): void {
    try {
      this.status = this.desk.contextStatus();
      this.cards = this.desk.memories();
      this.proposals = this.desk.suggestions();
    } catch (err) { this.note = '读取失败，请重新进入。'; }
  }

  private matches(): MemoryCard[] {
    const q = this.query.trim().toLowerCase();
    return this.cards.filter((item: MemoryCard) => item.category.includes(q) || item.body.toLowerCase().includes(q));
  }

  private edit(card: MemoryCard): void {
    this.category = card.category;
    this.content = card.body;
    this.current = card;
    this.note = '';
    this.deleting = false;
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 });
  }

  private save(): void {
    if (!this.current) return;
    try {
      this.desk.changeMemory(this.session, this.current, this.category, this.content, this.deleting);
      this.note = this.deleting ? '已删除记忆。' : '已保存到本机。可按需引用到其他会话。';
      this.current = undefined;
      this.query = '';
      this.reload();
    } catch (err) { this.note = '操作失败，请检查内容是否重复、条目是否已变更或达到 60 条上限。'; }
  }

  @Builder
  action(text: string, click: () => void) {
    IBestButton({ text, buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: click })
  }

  @Builder
  hint(text: string) {
    Text(text).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%')
  }

  @Builder
  heading(text: string) {
    Text(text).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  card(item: MemoryCard) {
    Column({ space: 9 }) {
      Text(item.category + ' · ' + item.origin).fontSize(13).fontColor($r('app.color.wb_accent'))
      Text(item.body).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      Row({ space: 8 }) {
        this.action(item.id ? '编辑' : '核对后保存', () => this.edit(item))
        if (item.id) {
          this.action('引用到本轮', () => {
            if (this.desk.citeMemory(item)) this.chat();
            else this.note = '请检查已选引用、数量或记忆是否已更新。';
          })
        }
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  editor(card: MemoryCard) {
    if (this.deleting) {
      this.heading('删除这条记忆？')
      Text(card.body).fontSize(15).fontColor($r('app.color.wb_text'))
      this.hint('已发出的会话记录仍然保留。')
      this.action('取消删除', () => { this.deleting = false; })
      this.action('确认删除', () => this.save())
    } else {
      this.hint('保存前请排除密码、令牌和其他敏感信息。')
      Row({ space: 6 }) {
        ForEach(memoryTypes, (type: string) => {
          Text(type).fontSize(14).textAlign(TextAlign.Center).layoutWeight(1).padding(9).borderRadius(9)
            .backgroundColor(this.category === type ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
            .fontColor(this.category === type ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
            .onClick(() => { this.category = type; })
        })
      }.width('100%')
      TextArea({ text: this.content, placeholder: '填写一条可跨会话复用的记忆' }).maxLength(400).height(150)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((value: string) => { this.content = value; })
      IBestButton({ text: '确认保存', btnBorderRadius: 8, btnWidth: '100%', disabled: !this.content.trim(),
        color: $r('app.color.wb_action'), onBtnClick: () => this.save() })
      if (card.id) { this.action('删除记忆', () => { this.deleting = true; }) }
    }
  }

  @Builder
  library() {
    this.heading('历史预算')
    Text(this.status).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_accent'))
    Row({ space: 6 }) {
      ForEach([2048,4096,8192,16384], (value: number) => {
        Text((value / 1024) + 'K').fontSize(15).layoutWeight(1).textAlign(TextAlign.Center).padding(10).borderRadius(9)
          .backgroundColor(this.desk.historyBudget === value ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
          .fontColor(this.desk.historyBudget === value ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
          .onClick(() => {
            try { this.desk.setHistoryBudget(value); this.status = this.desk.contextStatus(); this.note = ''; }
            catch (err) { this.note = '预算未更新。'; }
          })
      })
    }.width('100%')
    this.hint('仅估算历史文本，不含本轮输入、工具和回复。调整预算保留原始记录。')
    Divider()
    Row() {
      this.heading('长期记忆')
      Blank()
      this.action('新增记忆', () => this.edit({ id: '', category: '偏好', body: '', origin: '手动添加' }))
    }.width('100%')
    this.hint('同一工作区可复用。只在选为引用并发送后交给模型。')
    IBestField({ showLabel: false, leftIcon: 'search', hasBorder: false, value: this.query,
      placeholder: '搜索内容或分类', clearable: true, onChange: (v: IBestFieldValueType) => {
        this.query = v.toString(); this.limit = 6;
      } })
    if (this.proposals.length && !this.query) {
      this.heading('本次会话建议')
      ForEach(this.proposals, (item: MemoryCard) => { this.card(item) }, (item: MemoryCard) => item.origin)
    }
    if (this.cards.length) {
      Text('已保存 · ' + this.matches().length + ' 条').fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
      ForEach(this.matches().slice(0, this.limit), (item: MemoryCard) => { this.card(item) }, (item: MemoryCard) => item.id)
      if (this.matches().length > this.limit) { this.action('显示更多', () => { this.limit += 6; }) }
    } else if (!this.proposals.length) {
      this.hint('可以在会话中发送「我偏好用中文写发布说明」，再来这里核对提取建议。')
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.current) { this.current = undefined; this.note = ''; } else this.close();
        } })
        Text(this.current ? '核对记忆' : '记忆与上下文').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(this.cards.length + ' / 60').fontSize(13).fontColor($r('app.color.wb_muted'))
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.note) { Text(this.note).fontSize(14).lineHeight(20).fontColor($r('app.color.wb_accent')) }
      Scroll(this.scroll) {
        Column({ space: 12 }) {
          if (this.current) { this.editor(this.current) } else { this.library() }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 26 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).padding(16)
  }
}
