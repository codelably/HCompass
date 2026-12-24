import { IBestButton, IBestField, IBestFieldValueType, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ReferenceHit, ContextPreview, SourceCheck, ProjectContext } from './References';
import { Workspace } from './Workspace';

@ComponentV2
export struct ContextPanel {
  @Require @Param desk: Workspace;
  @Require @Param session: string;
  @Require @Param hits: ReferenceHit[];
  @Event back: () => void = () => {};
  @Event applied: () => void = () => {};
  @Local private list: ProjectContext[] = [];
  @Local private preview: ContextPreview | undefined = undefined;
  @Local private saving: boolean = false;
  @Local private deleting: boolean = false;
  @Local private include: boolean = false;
  @Local private name: string = '';
  @Local private notice: string = '';
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void { this.refresh(); }

  private refresh(): void {
    this.preview = undefined;
    this.saving = false;
    this.deleting = false;
    this.include = false;
    this.notice = '';
    try { this.list = this.desk.projectContexts(this.session); }
    catch (err) { this.notice = '读取失败，请重新进入当前会话。'; }
    this.scroll.scrollEdge(Edge.Top);
  }

  private inspect(item: ProjectContext): void {
    try {
      this.preview = this.desk.inspectContext(this.session, item.id);
      this.notice = '';
      this.scroll.scrollEdge(Edge.Top);
    } catch (err) { this.notice = '该组已失效，请重新打开。'; }
  }

  private save(): void {
    try {
      this.desk.saveProjectContext(this.session, this.name, this.hits, this.include);
      this.refresh();
      this.notice = '已保存在本机，可在同一工作区的其他会话中打开。';
    } catch (err) { this.notice = '未保存。请核对名称、引用版本和资料组数量。'; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted')).copyOption(CopyOptions.InApp)
  }

  @Builder
  draft(title: string, content: string) {
    Row({ space: 8 }) {
      Text(title).layoutWeight(1).fontSize(16).fontColor($r('app.color.wb_text')).fontWeight(FontWeight.Bold)
      IBestSwitch({ value: this.include, switchSize: 21, activeColor: $r('app.color.wb_action'),
        onChange: () => { this.include = !this.include; } })
    }.width('100%')
    this.hint(content)
  }

  @Builder
  create() {
    IBestField({ showLabel: false, value: this.name, placeholder: '资料组名称，最多 40 字',
      onChange: (v: IBestFieldValueType) => { this.name = v.toString().slice(0, 40); } })
    this.hint('将保存 ' + this.hits.length + ' 条引用的来源位置和版本。使用时重新读取，删除来源可能导致资料组失效。')
    ForEach(this.hits, (hit: ReferenceHit) => {
      Text(hit.label).fontSize(15).fontColor($r('app.color.wb_accent'))
      this.hint(hit.excerpt)
    })
    if (this.desk.chat.draft.trim()) {
      this.draft('同时保存草稿正文', this.desk.chat.draft)
    }
    this.hint('资料组可在同一工作区内使用。请勿保存密钥、口令或其他敏感数据。')
    IBestButton({ text: '保存到本机', btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: !this.name.trim() || (!this.hits.length && !this.include), onBtnClick: () => this.save() })
  }

  @Builder
  detail(value: ContextPreview) {
    Text(value.saved.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    this.hint('保存于 ' + new Date(value.saved.created).toLocaleString() + ' · ' + value.checks.length + ' 条引用')
    ForEach(value.checks, (check: SourceCheck, i: number) => {
      Column({ space: 8 }) {
        Text('资料 ' + (i + 1) + ' · ' + check.status).fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor(check.status === '一致' ? $r('app.color.wb_accent') : $r('app.color.wb_danger'))
        if (check.hit) {
          this.hint(check.hit.label)
          Text(check.hit.excerpt).fontSize(15).lineHeight(23).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
        } else { this.hint('来源已删除、已淘汰或原位置无内容。请回到资料页重新选择并保存新组。') }
      }.padding(14).width('100%').alignItems(HorizontalAlign.Start).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
    if (value.saved.draft) { this.draft('恢复草稿正文', value.saved.draft) }
    if (!value.checks.some((check: SourceCheck) => !check.hit)) {
      if (value.checks.some((check: SourceCheck) => check.status === '已更新')) {
        this.hint('上方展示的是最新内容。接受后将更新本组版本，仍需手动载入。')
        IBestButton({ text: '接受来源更新', btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => {
          try {
            this.preview = this.desk.updateContext(this.session, value);
            this.notice = '已更新，请核对后载入。';
            this.scroll.scrollEdge(Edge.Top);
          } catch (err) { this.notice = '内容再次变化，请返回后重新打开。'; }
        } })
      } else {
        this.hint('载入将替换本轮全部引用，不会覆盖已有草稿或自动发送。')
        IBestButton({ text: '载入本轮', btnBorderRadius: 8, disabled: !value.checks.length && !this.include,
          color: $r('app.color.wb_action'), onBtnClick: () => {
            try {
              this.desk.loadContext(this.session, value, this.include);
              this.applied();
            } catch (err) { this.notice = '未载入。请先处理已有草稿，或重新打开资料组核对来源。'; }
          } })
      }
    }
    if (this.deleting) {
      this.hint('删除本组及其中保存的草稿，原始资料不受影响。')
      IBestButton({ text: '确认删除资料组', plain: true, btnBorderRadius: 8, onBtnClick: () => {
        try { this.desk.deleteContext(this.session, value.saved); this.refresh(); }
        catch (err) { this.notice = '请重新打开资料组。'; }
      } })
    } else {
      IBestButton({ text: '删除资料组', plain: true, btnBorderRadius: 8, buttonSize: 'small', onBtnClick: () => { this.deleting = true; } })
    }
  }

  @Builder
  overview() {
    this.hint('同一工作区 · ' + this.list.length + ' / 12 组。用资料组保留当前引用，或同时保存一份任务草稿，稍后接着写。')
    IBestButton({ text: '新建资料组', btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: this.list.length >= 12 || (!this.hits.length && !this.desk.chat.draft.trim()), onBtnClick: () => {
        this.name = '项目资料 ' + (this.list.length + 1);
        this.notice = '';
        this.saving = true;
      } })
    if (!this.hits.length && !this.desk.chat.draft.trim()) { this.hint('请先选择资料或填写草稿，再新建资料组。') }
    ForEach(this.list, (item: ProjectContext) => {
      Column({ space: 8 }) {
        Text(item.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
        this.hint(item.points.length + ' 条引用' + (item.draft ? ' · 含草稿' : '') + ' · ' + new Date(item.created).toLocaleString())
        IBestButton({ text: '核对来源', btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => this.inspect(item) })
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
    })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.preview || this.saving) this.refresh();
          else this.back();
        } })
        Text(this.saving ? '新建资料组' : '项目资料组').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      if (this.notice) { this.hint(this.notice) }
      Scroll(this.scroll) {
        Column({ space: 14 }) {
          if (this.saving) { this.create() }
          else if (this.preview) {
            ForEach([this.preview], (value: ContextPreview) => { this.detail(value) })
          } else { this.overview() }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
