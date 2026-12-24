import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { CaseTarget, LanguagePoint, LanguageReport, ProjectStation, StationGroup } from './ProjectStation';
import { LineInput } from './LineRepair';
import { Workspace } from './Workspace';

@ComponentV2
export struct GroupChooser {
  @Require @Param station: ProjectStation;
  @Require @Param report: LanguageReport;
  @Event cancel: () => void = () => {};
  @Local private selected: number[] = [];

  private toggle(index: number): void {
    if (this.selected.includes(index)) this.selected = this.selected.filter((i: number) => i !== index);
    else if (this.selected.length < 6) {
      const row = this.report.items[index];
      this.selected = this.selected.filter((i: number) => this.report.items[i].name !== row.name ||
        this.report.items[i].line !== row.line).concat([index]).sort((a: number, b: number) => a - b);
    }
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('选择诊断 · ' + this.selected.length + ' / 6').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text'))
        Blank()
        IBestButton({ text: '返回', buttonSize: 'small', btnBorderRadius: 8, plain: true,
          disabled: this.station.busy, onBtnClick: () => this.cancel() })
      }.width('100%')
      Text('选择 2 至 6 处相关错误。同一行只选一条，下一步核对原文。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
      ForEach(this.report.items, (row: LanguagePoint, index: number) => {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text(row.name + ' · ' + row.line + ':' + row.column).layoutWeight(1).fontSize(14)
              .fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
            IBestButton({ text: this.selected.includes(index) ? '已选' : '选择', buttonSize: 'small',
              plain: !this.selected.includes(index), color: $r('app.color.wb_action'), btnBorderRadius: 8,
              disabled: this.station.busy || (!this.selected.includes(index) && this.selected.length >= 6),
              onBtnClick: () => this.toggle(index) })
          }.width('100%')
          Text('TS' + row.code + '  ' + row.label).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_danger'))
        }.padding(12).borderRadius(12).backgroundColor($r('app.color.wb_soft')).width('100%').alignItems(HorizontalAlign.Start)
      })
      IBestButton({ text: '核对所选源码', btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10,
        disabled: this.station.busy || this.selected.length < 2, onBtnClick: () => {
          this.station.prepareGroup(this.report, this.selected);
        } })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct StationGroupPanel {
  @Require @Param group: StationGroup;
  @Require @Param station: ProjectStation;
  @Require @Param desk: Workspace;
  @Event scrollTop: () => void = () => {};
  @Local private editing: number = -1;
  @Local private draft: string = '';

  @Builder
  note(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  line(value: string, color: Resource) {
    Text(value).width('100%').fontFamily('monospace').fontSize(13).lineHeight(21).fontColor(color)
  }

  @Builder
  entry(input: LineInput, index: number) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(input.name + ' · ' + input.line + ':' + input.column).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (this.group.fixes.length && this.editing === -1) {
          IBestButton({ text: '编辑', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => {
              this.draft = this.group.fixes[index].replacement;
              this.editing = index;
            } })
        }
      }.width('100%')
      if (input.assertion) {
        Text('关联用例 ' + input.label).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_action'))
      }
      if (!this.group.fixes.length) {
        if (input.assertion) {
          this.line(input.assertion, $r('app.color.wb_text'))
          this.note('实现从第 ' + input.first + ' 行开始 · 只替换第 ' + input.line + ' 行')
          this.line(input.snippet ?? '', $r('app.color.wb_text'))
        } else {
          this.note('TS' + input.code + '  ' + input.label)
          this.line(input.current, $r('app.color.wb_text'))
        }
      } else {
        this.line('− ' + input.current, $r('app.color.wb_danger'))
        if (this.editing === index) {
          TextArea({ text: this.draft }).fontFamily('monospace').fontSize(14).maxLength(512).height(84)
            .onChange((text: string) => { this.draft = text; })
          Row({ space: 10 }) {
            IBestButton({ text: '取消', plain: true, buttonSize: 'small', btnBorderRadius: 8,
              onBtnClick: () => { this.editing = -1; } })
            IBestButton({ text: '更新建议', buttonSize: 'small', btnBorderRadius: 8,
              color: $r('app.color.wb_action'), disabled: !this.draft.trim() || this.draft.trim() === input.current.trim() ||
                /[\r\n]/.test(this.draft), onBtnClick: () => {
                this.group.replace(index, this.draft);
                this.editing = -1;
              } })
          }.width('100%').justifyContent(FlexAlign.End)
        } else {
          this.line('+ ' + this.group.fixes[index].replacement, $r('app.color.wb_accent'))
          this.note(this.group.fixes[index].reason)
        }
      }
    }.padding(12).borderRadius(12).backgroundColor($r('app.color.wb_soft')).alignItems(HorizontalAlign.Start).width('100%')
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text((this.group.fixes.length ? '审阅修改' : '核对原文') + ' · ' + this.group.count + ' 个文件 · ' +
          this.group.inputs.length + ' 处').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          .layoutWeight(1)
        IBestButton({ text: this.station.generating ? '停止生成' : this.group.fixes.length ? '放弃' : this.group.fromCases ? '调整目标' : '重选',
          buttonSize: 'small', plain: true, btnBorderRadius: 8, disabled: this.station.busy && !this.station.generating,
          onBtnClick: () => {
            const cases = this.group.fromCases;
            this.station.discardGroup();
            if (cases) this.scrollTop();
          } })
      }.width('100%')
      if (!this.group.fixes.length) {
        this.note(this.desk.destination ? this.desk.chat.model + ' · ' + this.desk.destination :
          this.group.fromCases ? '本地演示 · 仅支持求和与乘法示例' : '本地演示 · 仅支持双文件版本号示例')
        this.note(this.group.fromCases ? '仅发送下方用例编号、断言与关联测试代码、实现路径、行列和片段。同一行只修改一次。' :
          '仅本次提供下方路径、坐标、诊断与原文行。不附带其他源码、会话历史或工具。')
      }
      ForEach(this.group.inputs, (input: LineInput, index: number) => {
        this.entry(input, index)
      }, (input: LineInput) => JSON.stringify([input.name, input.line]))
      if (!this.group.fixes.length) {
        IBestButton({ text: this.station.generating ? '正在生成…' : this.desk.destination ? '确认发送并生成' : '确认生成',
          btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10, disabled: this.station.busy,
          onBtnClick: () => { this.station.requestGroup(this.group); } })
      } else if (this.editing === -1) {
        if (this.group.preview?.total === 0) {
          this.note(this.group.fromCases ? '主源码复查通过。导入后请审阅交付，并在开发机复验用例。' : '联合复查通过。整组导入当前会话，不覆盖同名副本，不改动开发机。')
          IBestButton({ text: '确认整组导入', btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10,
            disabled: this.station.busy, onBtnClick: () => { this.station.saveGroup(this.group); } })
        } else {
          this.note(this.group.fromCases ? '将替换行一起发送至工作站，仅复查授权的主源码。' : '将以上替换行发送给工作站，在同一份快照中复查全部授权源码。')
          IBestButton({ text: '发送并联合复查', btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10,
            disabled: this.station.busy, onBtnClick: () => { this.station.previewGroup(this.group); } })
          if (this.group.preview) {
            this.note('仍有 ' + this.group.preview.total + ' 个错误，暂不能导入。请编辑建议或重新选择。')
            ForEach(this.group.preview.items, (point: LanguagePoint) => {
              Text(point.name + ' · ' + point.line + ':' + point.column + '  TS' + point.code + ' ' + point.label)
                .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_danger'))
            })
          }
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct CaseTargetCard {
  @Require @Param choice: CaseTarget;
  @Param busy: boolean = false;

  @Builder
  range(item: LanguagePoint) {
    Row({ space: 8 }) {
      Text('替换行').fontSize(13).fontColor($r('app.color.wb_muted'))
      TextInput({ text: this.choice.line }).type(InputType.Number).maxLength(5).height(34)
        .fontSize(14).layoutWeight(1).enabled(!this.busy)
        .onChange((text: string) => { this.choice.line = text; })
      Text('函数范围 ' + item.first + ' – ' + item.last).fontSize(13).fontColor($r('app.color.wb_muted'))
    }.width('100%')
    Row() {
      ForEach([0, 1, 2, 5], (n: number) => {
        IBestButton({ text: n ? '±' + n + ' 行' : '仅此行', buttonSize: 'small', btnBorderRadius: 8,
          color: $r('app.color.wb_action'), plain: this.choice.radius !== n, disabled: this.busy,
          onBtnClick: () => { this.choice.radius = n; } })
      })
    }.width('100%').justifyContent(FlexAlign.SpaceBetween)
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('用例 #' + this.choice.index).fontWeight(FontWeight.Medium).fontSize(15)
          .fontColor($r('app.color.wb_text'))
        Text(!this.choice.included ? '已排除' : this.choice.selected < 0 ? '待选择' : '已选择')
          .fontSize(12).fontColor(this.choice.included ? $r('app.color.wb_action') : $r('app.color.wb_muted'))
        Blank()
        IBestSwitch({ value: this.choice.included, switchSize: 21, activeColor: $r('app.color.wb_action'),
          onChange: () => { if (!this.busy) this.choice.included = !this.choice.included; } })
      }.width('100%')
      if (this.choice.included) {
        if (this.choice.issue) {
          Text(this.choice.issue).fontSize(13).fontColor($r('app.color.wb_danger'))
        } else {
          Text(this.choice.trace.assertion).fontFamily('monospace').fontSize(13).lineHeight(19)
            .fontColor($r('app.color.wb_text')).width('100%')
          if (this.choice.trace.total > this.choice.trace.items.length) {
            Text('仅列出前 ' + this.choice.trace.items.length + ' 处实现').fontSize(12).fontColor($r('app.color.wb_muted'))
          }
          ForEach(this.choice.trace.items, (item: LanguagePoint, index: number) => {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text(item.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
                Text(item.name + ' · ' + item.line).fontSize(12).fontColor($r('app.color.wb_muted'))
                  .wordBreak(WordBreak.BREAK_ALL)
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              if (this.choice.trace.total > 1) {
                IBestButton({ text: this.choice.selected === index ? '已选' : '选择', buttonSize: 'small', btnBorderRadius: 8,
                  color: $r('app.color.wb_action'), plain: this.choice.selected !== index, disabled: this.busy,
                  onBtnClick: () => { this.choice.choose(index); } })
              }
            }.width('100%')
          })
          if (this.choice.selected >= 0) {
            this.range(this.choice.trace.items[this.choice.selected])
          }
        }
      }
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.wb_soft')).borderRadius(12)
  }
}
