import { composerTrigger, removeTrigger } from './Triggers';
import { IBestButton, IBestField, IBestFieldValueType } from '@ibestservices/ibest-ui-v2';
import { ContextPanel } from './ContextPanel';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ReferenceHit, referenceId } from './References';
import { Workspace } from './Workspace';

@ComponentV2
export struct ReferencePanel {
  @Require @Param desk: Workspace;
  @Param mentionEnd: number = -1;
  @Param mention: string = '';
  @Event exitPage: () => void = () => {};
  @Local private projects: boolean = false;
  @Local private removing: string = '';
  @Local private changed: string[] = [];
  @Local private query: string = '';
  @Local private source: string = 'all';
  @Local private picks: ReferenceHit[] = [];
  @Local private results: ReferenceHit[] = [];
  @Local private chosen: ReferenceHit[] = [];
  @Local private notice: string = '';
  private session: string = '';
  private delay: number = -1;
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    this.chosen = this.desk.references.slice();
    if (this.mention) this.query = composerTrigger(this.mention, this.mentionEnd)?.query ?? '';
    else if (this.chosen.length) this.source = 'selected';
    this.refresh();
  }

  aboutToDisappear(): void { clearTimeout(this.delay); }

  private refresh(): void {
    clearTimeout(this.delay);
    this.notice = '';
    this.removing = '';
    this.changed = this.chosen.filter((item: ReferenceHit) => this.desk.referenceChanged(this.session, item)).map(referenceId);
    try {
      this.picks = this.source === 'all' && !this.query.trim() ? this.desk.recommendedMemories() : [];
      this.results = this.source === 'selected' ? [] : this.desk.searchReferences(this.query, this.source)
        .filter((hit: ReferenceHit) => !this.picks.some((pick: ReferenceHit) => referenceId(pick) === referenceId(hit)));
    } catch (err) {
      this.picks = [];
      this.results = [];
      this.notice = '本地检索失败，请重新打开会话。';
    }
  }

  private change(key: string): void {
    this.source = key;
    this.refresh();
    this.scroll.scrollEdge(Edge.Top);
  }

  private chosenIndex(item: ReferenceHit): number {
    return this.chosen.findIndex((value: ReferenceHit) => referenceId(item) === referenceId(value));
  }

  private toggle(item: ReferenceHit): void {
    const index = this.chosenIndex(item);
    this.notice = '';
    if (index >= 0) this.chosen = this.chosen.filter((value: ReferenceHit, i: number) => i !== index);
    else if (this.chosen.length === 4) this.notice = '最多引用 4 条，请先移除一条。';
    else this.chosen = this.chosen.concat([item]);
  }

  private apply(): void {
    if (this.desk.setReferences(this.session, this.chosen)) {
      if (this.mention && this.chosen.length && this.mention === this.desk.chat.draft) {
        this.desk.chat.draft = removeTrigger(this.mention, this.mentionEnd, '@');
      }
      this.exitPage();
    } else {
      this.change('selected');
      this.notice = '资料已变化，请移除旧引用后重新选择。';
    }
  }

  private page(item: ReferenceHit, start: number): void {
    try {
      const next = this.desk.resultPage(this.session, item, Math.max(0, start));
      this.results = this.results.map((row: ReferenceHit) => row.source === item.source ? next : row);
      this.removing = '';
      this.notice = '';
    } catch (err) { this.notice = '结果已不可读，请重新检索。'; }
  }

  @Builder
  output(item: ReferenceHit) {
    Text('第 ' + (item.start + 1) + '–' + (item.start + item.excerpt.length) + ' 字 · 共 ' + item.size)
      .fontSize(13).fontColor($r('app.color.wb_muted'))
    Row({ space: 8 }) {
      IBestButton({ text: '上一段', buttonSize: 'small', btnBorderRadius: 8, plain: true, disabled: !item.start,
        onBtnClick: () => this.page(item, item.start - 420) })
      IBestButton({ text: '下一段', buttonSize: 'small', btnBorderRadius: 8, plain: true,
        disabled: item.start + item.excerpt.length >= (item.size ?? 0),
        onBtnClick: () => this.page(item, item.start + item.excerpt.length) })
      IBestButton({ text: '末段', buttonSize: 'small', btnBorderRadius: 8, plain: true,
        disabled: item.start + item.excerpt.length >= (item.size ?? 0),
        onBtnClick: () => this.page(item, Math.max(0, (item.size ?? 0) - 420)) })
      IBestButton({ text: this.removing === item.source ? '确认删除' : '删除', buttonSize: 'small', btnBorderRadius: 8,
        plain: true, onBtnClick: () => {
          if (this.removing !== item.source) {
            this.removing = item.source;
            this.notice = '将删除整份长结果，依赖它的资料组会失效。';
          } else {
            try { this.desk.deleteResult(this.session, item); this.refresh(); }
            catch (err) { this.notice = '结果已变化，请重新检索。'; }
          }
        } })
    }
  }

  @Builder
  tab(key: string, title: string) {
    Text(title).fontSize(14).fontWeight(this.source === key ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.source === key ? $r('app.color.wb_accent') : $r('app.color.wb_muted'))
      .backgroundColor(this.source === key ? $r('app.color.wb_tint') : Color.Transparent)
      .height(36).textAlign(TextAlign.Center).layoutWeight(1).borderRadius(9)
      .onClick(() => this.change(key))
  }

  @Builder
  card(item: ReferenceHit) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(item.label).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_accent'))
          .fontWeight(FontWeight.Medium).layoutWeight(1)
        IBestButton({ text: this.chosenIndex(item) < 0 ? '引用' : '移除', buttonSize: 'small', btnBorderRadius: 8,
          plain: true, color: $r('app.color.wb_action'), onBtnClick: () => this.toggle(item) })
      }.width('100%')
      if (this.source === 'selected' && this.changed.includes(referenceId(item))) {
        Text('来源已变化或失效，请移除后重新选择').fontSize(14).fontColor('#C77527')
      }
      Text(item.excerpt).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      if (this.source === 'output') { this.output(item) }
    }.width('100%').padding(15).alignItems(HorizontalAlign.Start).borderRadius(9)
      .backgroundColor(this.chosenIndex(item) < 0 ? $r('app.color.wb_soft') : $r('app.color.wb_tint'))
  }

  build() {
    if (this.projects) {
      ContextPanel({ desk: this.desk, session: this.session, hits: this.chosen,
        back: () => { this.projects = false; this.refresh(); }, applied: () => this.exitPage() })
    } else { this.libraryPage() }
  }

  @Builder
  libraryPage() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '取消选择', action: () => this.exitPage() })
        Text('引用资料').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        IBestButton({ text: '项目资料组', btnBorderRadius: 8, plain: true, buttonSize: 'small', color: $r('app.color.wb_action'),
          onBtnClick: () => { clearTimeout(this.delay); this.projects = true; } })
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.source !== 'selected') {
        IBestField({ showLabel: false, value: this.query, placeholder: '搜索资料正文', leftIcon: 'search',
          clearable: true, hasBorder: false, onChange: (v: IBestFieldValueType) => {
            this.query = v.toString().slice(0, 100);
            clearTimeout(this.delay);
            this.results = [];
            this.delay = setTimeout(() => { this.change(this.source); }, 250);
          } }).borderRadius(9).clip(true)
      }
      Row({ space: 2 }) {
        this.tab('all', '全部')
        this.tab('file', '文件')
        this.tab('memory', '记忆')
        this.tab('chat', '会话')
      }.width('100%')
      Row({ space: 2 }) {
        this.tab('delivery', '已选交付')
        this.tab('output', '工具结果')
        this.tab('selected', '已选')
      }.width('100%')
      Text(this.source === 'selected' ? '只附加下方摘录与出处。发送后，引用会保留在本次会话记录中。' :
        this.source === 'output' ? '仅保留本会话近 7 天的最近 8 份。仅引用当前片段。' :
        this.source === 'delivery' ? '同一工作区各任务执行树选定的交付。改选后须重新核对。' :
        '本机检索文件、记忆、会话和已选交付。每条最多 420 字。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%')
      Scroll(this.scroll) {
        Column({ space: 12 }) {
          if (this.picks.length) {
            Text('根据草稿与会话目标推荐').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_accent'))
            ForEach(this.picks, (item: ReferenceHit) => { this.card(item) })
            Divider()
          }
          ForEach(this.source === 'selected' ? this.chosen : this.results, (item: ReferenceHit) => {
            this.card(item)
          })
          if (this.source === 'selected' ? !this.chosen.length : !this.results.length && !this.picks.length) {
            Text(this.source === 'selected' ? '尚未选择资料' : this.query ? '未找到匹配的片段，请换个关键词。' :
              this.source === 'output' ? '审批检索时开启「本次保留长结果」，可在这里查看超过 2048 字的结果。' :
              this.source === 'delivery' ? '在任务进度打开执行树，选择一份最终交付。' : '暂无资料。可先导入文档或完成一次对话。')
              .fontSize(15).lineHeight(24).fontColor($r('app.color.wb_muted')).padding(20)
          }
        }.width('100%').padding({ bottom: 16 })
      }.layoutWeight(1).align(Alignment.Top)
      if (this.notice) { Text(this.notice).fontSize(14).fontColor($r('app.color.wb_danger')) }
      Row({ space: 12 }) {
        Text('已选 ' + this.chosen.length + ' / 4').fontSize(14).fontColor($r('app.color.wb_muted'))
        Blank()
        IBestButton({ text: this.chosen.length ? '加入本轮' : '清空引用', btnBorderRadius: 8,
          disabled: !this.chosen.length && !this.desk.references.length,
          color: $r('app.color.wb_action'), onBtnClick: () => this.apply() })
      }.width('100%')
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
