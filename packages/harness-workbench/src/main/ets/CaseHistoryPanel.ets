import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { CasePage, CaseRow, ProjectStation } from './ProjectStation';

@ComponentV2
export struct CaseHistoryPanel {
  @Require @Param station: ProjectStation;
  @Require @Param page: CasePage;
  @Event openSource: () => void = () => {};
  @Event backToChat: () => void = () => {};
  @Event scrollTop: () => void = () => {};

  private selected(row: CaseRow): boolean {
    return this.station.selectedCases.some((item: CaseRow) => item.index === row.index);
  }

  private async open(run: string, offset: number = 0): Promise<void> {
    await this.station.showCases(run, offset);
    this.scrollTop();
  }

  private status(row: CaseRow): string {
    if (row.status === 'regressed') return '新增回归';
    if (row.status === 'persistent') return '仍失败';
    if (row.status === 'added') return '新增用例';
    if (row.status === 'uncertain') return '无法匹配';
    return '失败';
  }

  private time(ended: string): string {
    return ended.slice(0, 10) + ' ' + ended.slice(11, 19) + ' UTC';
  }

  @Builder
  note(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).wordBreak(WordBreak.BREAK_ALL)
  }

  @Builder
  summary() {
    Row({ space: 6 }) {
      Text('验证记录').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      Blank()
      IBestButton({ text: '返回', buttonSize: 'small', plain: true, btnBorderRadius: 8,
        disabled: this.station.busy, onBtnClick: () => { this.station.closeCases(); } })
    }.width('100%')
    Row({ space: 8 }) {
      IBestButton({ text: '更早', buttonSize: 'small', plain: true, btnBorderRadius: 8,
        disabled: this.station.busy || !this.page.older, onBtnClick: () => { this.open(this.page.older ?? ''); } })
      Text(this.page.position + ' / ' + this.page.count).fontSize(13).fontColor($r('app.color.wb_muted'))
      IBestButton({ text: '较新', buttonSize: 'small', plain: true, btnBorderRadius: 8,
        disabled: this.station.busy || !this.page.newer, onBtnClick: () => { this.open(this.page.newer ?? ''); } })
      Blank()
      IBestButton({ text: '最新', buttonSize: 'small', plain: true, btnBorderRadius: 8,
        disabled: this.station.busy, onBtnClick: () => { this.open(''); } })
    }.width('100%')
    Column({ space: 6 }) {
      Text((this.page.change ? '候选 ' + this.page.change.slice(0, 12) : '提交基线') +
        (this.page.retried ? ' · 复跑' : '')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      this.note(this.time(this.page.ended))
      Text('通过 ' + this.page.passed + '   失败 ' + this.page.failed + '   跳过 ' + this.page.skipped)
        .fontSize(15).fontColor($r('app.color.wb_text'))
      if (this.page.phase && this.page.phase !== 'test') {
        this.note('验证流程未通过，请核查开发机回执。')
      }
      if (this.page.base && this.page.baseEnded) {
        Divider().margin({ top: 4, bottom: 4 })
        this.note('对照基线 · ' + this.time(this.page.baseEnded))
        Row({ space: 12 }) {
          Text('已修复 ' + this.page.totals.fixed).fontColor($r('app.color.wb_accent')).fontSize(14)
          Text('新增回归 ' + this.page.totals.regressed).fontSize(14).fontColor(this.page.totals.regressed > 0 ?
            $r('app.color.wb_danger') : $r('app.color.wb_text'))
          Text('仍失败 ' + this.page.totals.persistent).fontSize(14).fontColor($r('app.color.wb_text'))
        }.width('100%')
        if (this.page.fixedIndices.length) {
          this.note('恢复通过 · #' + this.page.fixedIndices.join('、#') +
            (this.page.totals.fixed > 8 ? ' 等' : ''))
        }
        if (this.page.totals.added + this.page.totals.removed + this.page.totals.uncertain > 0) {
          this.note('新增用例 ' + this.page.totals.added + ' · 移除 ' + this.page.totals.removed +
            ' · 无法匹配 ' + this.page.totals.uncertain)
        }
      } else {
        this.note('没有可对照的更早基线。')
      }
    }.width('100%').padding(14).borderRadius(12).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  failure(row: CaseRow) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('#' + row.index + (row.kind === 'assertion' ? '  断言失败' : '  执行错误'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Text(this.status(row)).fontSize(13).fontColor(row.status === 'regressed' ?
          $r('app.color.wb_danger') : $r('app.color.wb_muted'))
        Blank()
        if (row.source) {
          IBestSwitch({ value: this.selected(row), switchSize: 21, activeColor: $r('app.color.wb_action'),
            onChange: () => { this.station.selectCase(row); } })
        }
      }.width('100%')
      if (row.source) {
        Row({ space: 8 }) {
          Text(row.source.name + ' · ' + row.source.line + ':' + row.source.column).layoutWeight(1)
            .fontSize(13).lineHeight(20).wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.wb_muted'))
          if (this.station.language) {
            IBestButton({ text: '定位', buttonSize: 'small', plain: true, btnBorderRadius: 8,
              disabled: this.station.busy, onBtnClick: () => {
                this.openSource();
                this.station.locateCase(row);
              } })
          }
        }.width('100%')
      } else {
        this.note('未匹配到当前授权的测试行。')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      this.summary()
      if (this.page.failed) {
        if (this.station.language && this.station.catalog?.caseRepair && this.page.failed >= 2) {
          Text('已选 ' + this.station.selectedCases.length + ' / 6 项 · 至少选择 2 条断言可联合修复。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
          if (this.page.change) {
            this.note('追踪不叠加历史候选变更。')
          }
          Row() {
            IBestButton({ text: '联合分析', btnWidth: '48%', plain: true, btnBorderRadius: 10,
              color: $r('app.color.wb_action'), disabled: this.station.busy || !this.station.selectedCases.length,
              onBtnClick: async () => { if (await this.station.draftCases()) this.backToChat(); } })
            IBestButton({ text: '追踪并联合修复', btnWidth: '48%', btnBorderRadius: 10,
              color: $r('app.color.wb_action'), disabled: this.station.busy || !!this.station.group ||
                this.station.selectedCases.length < 2,
              onBtnClick: async () => {
                await this.station.prepareCaseGroup();
                if (this.station.caseTargets.length) this.openSource();
              } })
          }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        } else {
          this.note('选择 1 至 6 项，将用例序号、失败类别、位置和对应测试行加入草稿。')
          IBestButton({ text: '联合分析 · 已选 ' + this.station.selectedCases.length + ' 项', btnWidth: '100%',
            btnBorderRadius: 10, color: $r('app.color.wb_action'),
            disabled: this.station.busy || !this.station.selectedCases.length, onBtnClick: async () => {
              if (await this.station.draftCases()) this.backToChat();
            } })
        }
        ForEach(this.page.items, (row: CaseRow) => {
          this.failure(row)
          Divider()
        }, (row: CaseRow) => this.page.run + ':' + row.index)
        if (this.page.failed > 8) {
          Row({ space: 10 }) {
            IBestButton({ text: '上一页', plain: true, buttonSize: 'small', btnBorderRadius: 8,
              disabled: this.station.busy || this.page.offset === 0,
              onBtnClick: () => { this.open(this.page.run, this.page.offset - 8); } })
            this.note((this.page.offset + 1) + '–' + (this.page.offset + this.page.items.length) + ' / ' + this.page.failed)
            IBestButton({ text: '下一页', plain: true, buttonSize: 'small', btnBorderRadius: 8,
              disabled: this.station.busy || this.page.offset + 8 >= this.page.failed,
              onBtnClick: () => { this.open(this.page.run, this.page.offset + 8); } })
          }.width('100%').justifyContent(FlexAlign.Center)
        }
      } else {
        this.note('本次没有失败用例。写回条件请在开发机核对。')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
