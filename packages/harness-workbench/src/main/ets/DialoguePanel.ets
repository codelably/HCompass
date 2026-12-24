import { common } from '@kit.AbilityKit';
import { exportDocument } from './ProjectPicker';
import { IBestField, IBestFieldValueType, IBestButton } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { SessionMatch } from '@codelably/harness';
import { SessionEdge } from './Spaces';
import { Workspace } from './Workspace';

@ComponentV2
export struct DialoguePanel {
  @Require @Param desk: Workspace;
  @Param initial: string = '';
  @Event close: () => void = () => {};
  @Local private query: string = '';
  @Local private rows: SessionMatch[] = [];
  @Local private selected: number[] = [];
  @Local private target: string = '';
  @Local private relations: SessionEdge[] = [];
  @Local private saved: string = '';
  @Local private output: string = '';
  @Local private batchSize: number = 0;
  @Local private note: string = '';

  aboutToAppear(): void {
    this.query = this.initial.trim();
    this.run();
  }

  private async saveFile(): Promise<void> {
    try {
      const text = this.desk.exportMessages(this.target, this.selected);
      if (text !== this.output) throw new Error('Changed');
      const done = await exportDocument(this.getUIContext().getHostContext() as common.UIAbilityContext, 'conversation.md', text);
      this.saved = done ? '已保存所选消息。' : '';
    } catch (e) { this.saved = '无法保存。请核对消息是否仍然存在并重新选择文件。'; }
  }

  private run(more: boolean = false): void {
    this.note = '';
    if (!more) {
      this.rows = [];
      this.batchSize = 0;
      this.selected = [];
      this.target = '';
    }
    try {
      this.relations = this.desk.family(this.desk.chat.session);
      const query = this.query.trim();
      const rows = this.desk.searchMessages(query, query ? '' : this.desk.chat.session, this.rows.length);
      this.rows = this.rows.concat(rows);
      this.batchSize = rows.length;
    } catch (e) { this.note = '检索未完成，请重新查询。'; }
  }

  private toggle(hit: SessionMatch): void {
    this.note = '';
    if (this.target && this.target !== hit.session) {
      this.note = '每次只能导出一个会话，请先清空选择。';
      return;
    }
    if (this.selected.includes(hit.seq)) this.selected = this.selected.filter((seq: number) => seq !== hit.seq);
    else this.selected = this.selected.concat([hit.seq]);
    this.target = this.selected.length ? hit.session : '';
  }

  private locate(session: string, seq: number): void {
    try {
      if (seq) this.desk.locateMessage(session, seq);
      else this.desk.select(session);
      this.close();
    } catch (e) { this.note = '消息已变化或有未处理的操作，请重新检索。'; }
  }

  @Builder
  action(label: string, fn: () => void, primary: boolean = false) {
    IBestButton({ text: label, buttonSize: 'small', plain: !primary, btnBorderRadius: 8,
      color: $r('app.color.wb_accent'), onBtnClick: fn }).margin({ right: 8 })
  }

  @Builder
  result(hit: SessionMatch) {
    Column({ space: 9 }) {
      Text(hit.title).fontWeight(FontWeight.Medium).fontSize(16).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontColor($r('app.color.wb_text'))
      Text(hit.role + ' · #' + hit.seq).fontSize(13).fontColor($r('app.color.wb_accent'))
      Text(hit.text).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text'))
      Flex({ wrap: FlexWrap.Wrap }) {
        this.action('定位原文', () => this.locate(hit.session, hit.seq))
        this.action('建子会话', () => {
          try { this.desk.branchMessage(hit.session, hit.seq); this.close(); }
          catch (e) { this.note = '请先处理当前草稿、任务或引用，再建立关联。'; }
        })
        this.action(this.target === hit.session && this.selected.includes(hit.seq) ? '已选' : '选择',
          () => this.toggle(hit), this.target === hit.session && this.selected.includes(hit.seq))
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14)
      .backgroundColor($r('app.color.wb_soft')).borderRadius(12)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 4 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.output) this.output = ''; else this.close();
        } })
        Text(this.output ? '导出预览' : '消息检索').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text(this.desk.space()?.name ?? '默认工作区').fontSize(13).fontColor($r('app.color.wb_muted'))
          .maxLines(1).constraintSize({ maxWidth: '42%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').height(52)
      if (this.output) {
        Text('长按或选中复制 Markdown。导出的是完整消息，分享前请核对正文和附带资料。')
          .fontSize(14).fontColor($r('app.color.wb_muted'))
        this.action('保存 Markdown', () => { this.saveFile(); }, true)
        if (this.saved) { Text(this.saved).fontSize(14).fontColor($r('app.color.wb_muted')) }
        Scroll() {
          Text(this.output).width('100%').fontSize(15).lineHeight(24).fontColor($r('app.color.wb_text'))
            .copyOption(CopyOptions.LocalDevice)
        }.align(Alignment.Top).layoutWeight(1)
      } else {
        Row() {
          IBestField({ showLabel: false, hasBorder: false, clearable: true, value: this.query, maxlength: 120,
            placeholder: '查找本项目的消息', leftIcon: 'search',
            onChange: (v: IBestFieldValueType) => { this.query = v.toString(); } }).layoutWeight(1)
          this.action('检索', () => this.run(), true)
        }.width('100%')
        Text(this.note || '留空查看当前会话。子会话只关联原消息，不复制历史。')
          .fontSize(14).lineHeight(20).fontColor(this.note ? $r('app.color.wb_danger') : $r('app.color.wb_muted'))
        List({ space: 12 }) {
          ForEach(this.relations, (edge: SessionEdge) => {
            ListItem() {
              Text((edge.parent ? '父会话 · ' : '子会话 · ') + edge.title + '  ›')
                .width('100%').padding(12).borderRadius(9).backgroundColor($r('app.color.wb_tint'))
                .fontSize(14).fontColor($r('app.color.wb_accent'))
                .onClick(() => this.locate(edge.session, edge.parent ? edge.seq : 0))
            }
          })
          if (!this.rows.length) {
            ListItem() { Text('没有匹配的消息').fontSize(15).fontColor($r('app.color.wb_muted')).padding(12) }
          }
          ForEach(this.rows, (hit: SessionMatch) => {
            ListItem() { this.result(hit) }
          }, (hit: SessionMatch) => JSON.stringify([hit.session, hit.seq, hit.text,
            this.target === hit.session && this.selected.includes(hit.seq)]))
          if (this.batchSize === 30) {
            ListItem() { this.action('查看更多', () => this.run(true)) }
          }
        }.layoutWeight(1).width('100%')
        if (this.selected.length) {
          Row() {
            this.action('清空选择', () => { this.target = ''; this.selected = []; })
            Blank()
            Text('已选 ' + this.selected.length + ' 条').fontSize(14).fontColor($r('app.color.wb_muted'))
              .margin({ right: 12 })
            this.action('导出', () => {
              try { this.saved = ''; this.output = this.desk.exportMessages(this.target, this.selected); }
              catch (e) { this.note = '每次最多导出 100 条仍存在的消息。请重新选择。'; }
            }, true)
          }.width('100%')
        }
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, bottom: 16 })
  }
}
