import { ProjectRule } from '@codelably/harness';
import { IBestButton, IBestField, IBestFieldValueType, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ReferenceHit, referenceId } from './References';
import { BudgetReport, TurnBudget, Workspace } from './Workspace';

@ComponentV2
export struct BudgetPanel {
  @Require @Param desk: Workspace;
  @Event exitPage: () => void = () => {};
  @Local private report?: BudgetReport;
  @Local private cap: number = 0;
  @Local private history: boolean = true;
  @Local private tools: boolean = true;
  @Local private goal: boolean = true;
  @Local private hits: ReferenceHit[] = [];
  @Local private note: string = '';
  @Local private matches: number[] = [];
  @Local private page: number = 0;
  @Local private query: string = '';
  @Local private revision: number = 0;
  private session: string = '';
  private original: number = 0;

  aboutToAppear(): void {
    this.session = this.desk.chat.session;
    const budget = this.desk.turnBudget;
    this.cap = budget?.maxTokens ?? 0;
    this.history = !budget?.omitHistory;
    this.tools = !budget?.omitTools;
    this.goal = !budget?.omitGoal;
    this.resetHits();
  }

  private resetHits(): void {
    this.hits = this.desk.references.slice();
    try {
      this.original = this.desk.previewBudget(this.session, { omitGoal: false }, this.hits).preview.total;
    } catch (err) { this.original = 0; }
    this.refresh();
  }

  private options(): TurnBudget {
    return { maxTokens: this.cap || undefined, omitHistory: !this.history, omitGoal: !this.goal, omitTools: !this.tools };
  }

  private refresh(): void {
    this.note = '';
    try {
      this.report = this.desk.previewBudget(this.session, this.options(), this.hits);
      this.search();
      this.revision++;
    } catch (err) {
      this.report = undefined;
      this.note = '无法预览，请返回普通文本会话后重试。';
    }
  }

  private search(): void {
    const messages = this.report?.preview.messages ?? [];
    const term = this.query.trim().toLowerCase();
    const list: number[] = [];
    for (let i = messages.length - 2; i >= 0; i -= 2) {
      if (!term || messages[i].content.toLowerCase().includes(term) ||
        messages[i + 1].content.toLowerCase().includes(term)) list.push(i / 2);
    }
    this.matches = list;
    this.page = 0;
  }

  private apply(): void {
    if (!this.report) return;
    try {
      this.desk.applyBudget(this.session, this.options(), this.hits, this.report.preview.seq);
      this.exitPage();
    } catch (err) { this.note = '历史或引用已变化，请返回重新核对。'; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).width('100%')
  }

  @Builder
  preset(value: number) {
    IBestButton({ text: value ? value / 1024 + 'K' : '默认', buttonSize: 'small', btnBorderRadius: 8,
      plain: this.cap !== value, color: $r('app.color.wb_action'),
      onBtnClick: () => { this.cap = value; this.refresh(); } }).layoutWeight(1)
  }

  @Builder
  breakdown() {
    Column({ space: 12 }) {
      Row() {
        Text('预计输入').fontSize(15).fontColor($r('app.color.wb_text'))
        Blank()
        Text((this.report?.preview.total ?? 0) + (this.cap ? ' / ' + this.cap : '') + ' Token')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.report?.preview.fits ? $r('app.color.wb_accent') : $r('app.color.wb_danger'))
      }.width('100%')
      if (this.cap) {
        Progress({ value: Math.min(this.cap, this.report?.preview.total ?? 0), total: this.cap, type: ProgressType.Linear })
          .color($r('app.color.wb_action')).width('100%')
      }
      Row({ space: 5 }) {
        this.preset(0)
        this.preset(2048)
        this.preset(4096)
        this.preset(8192)
        this.preset(16384)
      }.width('100%')
      if (this.report && !this.report.preview.fits) {
        Text(this.report.length > 32000 ? '输入超过 32000 个码元，请缩短草稿或移除引用。' :
          '已省略全部历史，仍超出 ' + (this.report.preview.total - this.cap) + ' Token。请精简输入或提高预算。')
          .fontSize(14).lineHeight(21).fontColor($r('app.color.wb_danger'))
      } else if (this.report && this.original > this.report.preview.total) {
        this.hint('较默认少约 ' + (this.original - this.report.preview.total) + ' Token，原会话保持不变。')
      } else {
        this.hint('先保留本轮输入与工具，剩余空间分给历史。默认只限制历史。')
      }
    }.width('100%').padding(16).borderRadius(9).backgroundColor($r('app.color.wb_tint'))
  }

  @Builder
  line(name: string, cost: number, enabled: boolean, key: string) {
    Row({ space: 12 }) {
      Text(name).fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
      Text(cost.toString()).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_accent'))
      if (key) {
        IBestSwitch({ value: enabled, switchSize: 21, activeColor: $r('app.color.wb_action'),
          onChange: () => {
            if (key === 'history') this.history = !this.history;
            if (key === 'tools') this.tools = !this.tools;
            if (key === 'goal') this.goal = !this.goal;
            this.refresh();
          } })
      }
    }.width('100%').height(32)
  }

  @Builder
  sources() {
    Column({ space: 10 }) {
      this.line('草稿', this.report?.draft ?? 0, true, '')
      if (this.desk.goal) {
        this.line('会话目标', this.report?.goal ?? 0, this.goal, 'goal')
        this.hint(this.desk.goal)
      }
      ForEach(this.desk.activeRules, (rule: ProjectRule) => {
        this.line(rule.path, rule.tokens, true, '')
        this.hint(rule.text)
      })
      this.line('历史正文', this.report?.preview.historyTokens ?? 0, this.history, 'history')
      this.hint('纳入 ' + (this.report?.preview.sources.length ?? 0) + ' 轮 · 省略 ' + (this.report?.preview.omitted ?? 0) + ' 轮')
      this.line('工具定义', this.report?.preview.toolTokens ?? 0, this.tools, 'tools')
      this.hint(this.tools ? this.report?.preview.tools.join('、') || '没有可用工具' : '本轮不提供工具，也不执行工具调用。')
      ForEach(this.hits, (hit: ReferenceHit, i: number) => {
        Row({ space: 8 }) {
          Text('资料 ' + (i + 1) + ' · ' + hit.label).fontSize(14).fontColor($r('app.color.wb_text')).layoutWeight(1)
          Text((this.report?.citations[i] ?? 0).toString()).fontSize(15).fontColor($r('app.color.wb_accent'))
          HarnessIconButton({ icon: 'cross', label: '移除资料 ' + (i + 1), action: () => {
            this.hits = this.hits.filter((item: ReferenceHit) => referenceId(item) !== referenceId(hit));
            this.refresh();
          } })
        }.width('100%')
      }, (hit: ReferenceHit, i: number) => referenceId(hit) + i.toString())
      if (this.hits.length < this.desk.references.length) {
        IBestButton({ text: '还原引用', btnBorderRadius: 8, plain: true, buttonSize: 'small', onBtnClick: () => this.resetHits() })
      }
    }.width('100%').padding(16).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  exchange(index: number) {
    Column({ space: 8 }) {
      Text((this.report?.preview.sources[index]?.summary ? '交接摘要' : '历史对话') +
        (this.report?.preview.sources[index]?.excerpt ? ' · 摘录' : ' · 完整') + '  #' +
        this.report?.preview.sources[index]?.question + ' → #' + this.report?.preview.sources[index]?.answer)
        .fontColor($r('app.color.wb_accent')).fontSize(14)
      this.hint('用户')
      Text(this.report?.preview.messages[index * 2]?.content ?? '').fontSize(15).lineHeight(22)
        .fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      this.hint('助手')
      Text(this.report?.preview.messages[index * 2 + 1]?.content ?? '').fontSize(15).lineHeight(22)
        .fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).borderRadius(9).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  included() {
    Text('本轮带入的历史').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
    IBestField({ showLabel: false, value: this.query, placeholder: '仅搜索本轮带入的正文', leftIcon: 'search',
      clearable: true, hasBorder: false, onChange: (v: IBestFieldValueType) => {
        this.query = v.toString().slice(0, 100);
        this.search();
      } }).borderRadius(9).clip(true)
    if (this.matches.length) {
      Row() {
        IBestButton({ text: '较新', disabled: this.page === 0, buttonSize: 'small', btnBorderRadius: 8, plain: true,
          onBtnClick: () => { this.page--; } })
        Blank()
        Text((this.page + 1) + ' / ' + this.matches.length).fontColor($r('app.color.wb_muted')).fontSize(14)
        Blank()
        IBestButton({ text: '更早', disabled: this.page + 1 >= this.matches.length, buttonSize: 'small', btnBorderRadius: 8,
          plain: true, onBtnClick: () => { this.page++; } })
      }.width('100%')
      ForEach([this.matches[this.page]], (index: number) => {
        this.exchange(index)
      }, (index: number) => this.revision + '-' + index)
    } else { this.hint('没有匹配内容，可用 @ 检索原会话。') }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '放弃修改', action: () => this.exitPage() })
        Text('本轮上下文').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (this.desk.turnBudget) {
          IBestButton({ text: '恢复默认', btnBorderRadius: 8, plain: true, buttonSize: 'small',
            onBtnClick: () => { this.desk.turnBudget = undefined; this.exitPage(); } })
        }
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      Scroll() {
        Column({ space: 14 }) {
          if (this.report) {
            // 带参数的 Builder 捕获旧值，按预览版本更新分项和开关。
            ForEach([this.revision], (version: number) => {
              this.breakdown()
              this.sources()
            }, (version: number) => version.toString())
            this.hint('仅估算首次请求的正文和工具定义，不含协议开销、工具返回及回复。实际用量以模型上报为准。')
            if (this.report.preview.sources.length) { this.included() }
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
      if (this.note) { Text(this.note).fontSize(14).fontColor($r('app.color.wb_danger')) }
      this.hint('应用后返回草稿，仅本轮跳过自动摘要。不会发送请求。')
      IBestButton({ text: '应用到本轮', btnBorderRadius: 8, color: $r('app.color.wb_action'), disabled: !this.report?.preview.fits,
        onBtnClick: () => this.apply() })
    }.width('100%').constraintSize({ maxWidth: 720 }).height('100%').padding(16)
  }
}
