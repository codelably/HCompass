import { DeliveryPanel } from './DeliveryPanel';
import { CaseTargetCard, GroupChooser, StationGroupPanel } from './StationGroupPanel';
import { LineApproval, LineFix } from './LineRepair';
import { Workspace } from './Workspace';
import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { CaseTarget, AssertionTrace, LanguagePoint, LanguageReport, ProjectStation } from './ProjectStation';
import { StationFile } from './Workstation';

@ComponentV2
export struct StationLanguagePanel {
  @Require @Param desk: Workspace;
  @Event scrollTop: () => void = () => {};
  @Event reselectCases: () => void = () => {};
  @Event backToChat: () => void = () => {};
  @Local private reviewing: boolean = false;
  @Monitor('station.delivery')
  closeDelivery(): void { this.reviewing = false; }
  @Local private choosing: boolean = false;
  @Monitor('station.report')
  changedReport(): void { this.choosing = false; }
  @Local private granting: string = '';
  @Local private includeLines: boolean = false;
  @Require @Param station: ProjectStation;
  @Local private radius: number = 2;
  @Local private row: string = '';
  @Local private col: string = '';
  @Local private draft: string = '';
  @Local private newName: string = '';
  @Local private editing: boolean = false;
  @Local private approve: boolean = false;

  @Monitor('station.point')
  selectPoint(): void {
    const point = this.station.point;
    this.radius = 2;
    this.newName = '';
    this.row = point ? String(point.line) : '';
    this.col = point ? String(point.column) : '';
    this.draft = point ? this.original(point) : '';
    this.editing = false;
    this.approve = false;
  }

  aboutToAppear(): void { this.selectPoint(); }

  private original(point: LanguagePoint): string {
    return this.station.body.split(/\r\n|\r|\n/)[point.line - 1] ?? '';
  }

  private excerpt(point: LanguagePoint): string {
    const lines = this.station.body.split(/\r\n|\r|\n/);
    const view: string[] = [];
    for (let i = Math.max(0, point.line - 3); i < Math.min(point.line + 2, lines.length); i++) {
      const start = i + 1 === point.line ? Math.max(0, point.column - 60) : 0;
      view.push((i + 1 === point.line ? '› ' : '  ') + (i + 1) + '  ' + (start ? '…' : '') +
        lines[i].slice(start, start + 180) + (lines[i].length > start + 180 ? '…' : ''));
    }
    return view.join('\n');
  }

  private open(file: StationFile): void {
    const point: LanguagePoint = { name: file.name, line: 1, column: 1, label: '', code: 0 };
    this.station.locate(point);
  }

  private title(report: LanguageReport): string {
    if (report.action === 'rename') {
      const names = new Set<string>(report.items.map((item: LanguagePoint) => item.name));
      return '重命名预览 · ' + names.size + ' 个文件 · ' + report.total + ' 处';
    }
    if (report.action === 'previewMain') return '主源码复查 · ' + report.total + ' 个错误';
    const labels: string[] = ['工作站诊断', '修改后复查', '定义', '引用', '实现', '类型说明'];
    const index = ['diagnostics', 'preview', 'definition', 'references', 'implementation', 'hover'].indexOf(report.action);
    const suffix = report.action === 'preview' || report.action === 'diagnostics' ? ' 个错误' : ' 项';
    return labels[index] + ' · ' + report.total + suffix;
  }

  @Builder
  hint(text: string) {
    Text(text).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  heading(text: string) {
    Text(text).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  location(item: LanguagePoint, navigable: boolean) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(item.name + ' · ' + item.line + ':' + item.column).layoutWeight(1)
          .fontSize(14).fontColor($r('app.color.wb_text')).fontWeight(FontWeight.Medium)
        if (navigable) {
          IBestButton({ text: '定位', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => { this.station.locate(item); } })
        }
      }.width('100%')
      if (item.label) {
        Text((item.code ? 'TS' + item.code + '  ' : '') + item.label).fontSize(13).lineHeight(20)
          .fontColor(item.code ? $r('app.color.wb_danger') : $r('app.color.wb_muted'))
      }
    }.width('100%').padding(12).borderRadius(12).backgroundColor($r('app.color.wb_soft'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  results(report: LanguageReport) {
    Row({ space: 8 }) {
      this.heading(this.title(report))
      Blank()
      if (report.action === 'diagnostics' && report.items.length > 1 && this.station.catalog?.batchPreview) {
        IBestButton({ text: '联合修复', buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_action'),
          disabled: this.station.busy, onBtnClick: () => { this.choosing = true; } })
      }
    }.width('100%')
    if (report.action === 'rename') { this.hint('仅预览当前授权文件的符号引用。请在 IDE 核对同名冲突，工作台不会修改源码。') }
    if (report.items.length < report.total) { this.hint('仅显示前 ' + report.items.length + ' 项。') }
    ForEach(report.items, (item: LanguagePoint) => {
      this.location(item, report.action !== 'preview' && report.action !== 'previewMain' && report.action !== 'hover')
    })
    if ((report.action === 'preview' || report.action === 'previewMain') && report.total > 0) {
      this.hint('仍有错误，不能导入。请继续编辑或放弃建议。')
    }
    if ((report.action === 'preview' || report.action === 'previewMain') && this.station.candidate) {
      this.hint(report.action === 'previewMain' ? '尚未运行用例。请导入副本、暂存变更，再由开发机复验。' : '授权文件复查通过。导入会话不会修改开发机，也不会覆盖同名副本。')
      IBestButton({ text: '确认导入副本', color: $r('app.color.wb_action'), btnWidth: '100%', btnBorderRadius: 10, disabled: this.station.busy,
        onBtnClick: () => { this.station.saveCandidate(); } })
    }
  }

  @Builder
  navigate(label: string, action: string) {
    IBestButton({ text: label, plain: true, buttonSize: 'small', btnBorderRadius: 8, disabled: this.station.busy,
      onBtnClick: () => { this.station.inspect(action, Number(this.row), Number(this.col)); } })
  }

  @Builder
  shareLine(approval: LineApproval) {
    Column({ space: 10 }) {
      this.heading('仅本次发送 · 第 ' + approval.input.line + ' 行')
      this.hint(this.desk.destination ? this.desk.chat.model + ' · ' + this.desk.destination :
        approval.input.assertion ? '本地演示 · 仅支持求和示例' : '本地演示 · 仅支持版本号示例')
      if (approval.input.assertion) {
        this.hint(approval.input.assertion.includes('\n') ? '失败断言与关联测试代码' : '失败断言')
        this.code(approval.input.assertion)
        this.hint('实现片段 · 从第 ' + approval.input.first + ' 行开始')
        this.code(approval.input.snippet ?? '')
        this.hint('只发送所示测试代码、片段、实现路径和行列。仅建议替换第 ' + approval.input.line + ' 行。')
      } else {
        this.code(approval.input.current)
        this.hint('仅使用上方的文件名、行列、诊断和这一行原文。不会附带相邻源码、会话历史或工具。')
      }
      Row({ space: 10 }) {
        IBestButton({ text: this.station.generating ? '停止生成' : '取消', plain: true, buttonSize: 'small',
          btnBorderRadius: 8, onBtnClick: () => this.station.discardLine() })
        Blank()
        if (this.station.generating) {
          this.hint('正在生成建议…')
        } else {
          IBestButton({ text: this.desk.destination ? '确认发送并生成' : '确认生成', buttonSize: 'small',
            color: $r('app.color.wb_action'), btnBorderRadius: 8, disabled: this.station.busy,
            onBtnClick: () => { this.station.requestLine(approval); } })
        }
      }.width('100%')
    }.padding(12).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.wb_soft')).borderRadius(12)
  }

  @Builder
  compareLine(point: LanguagePoint, fix: LineFix) {
    this.heading('修改建议 · 第 ' + point.line + ' 行')
    this.hint('− 原文　＋ 建议替换')
    Column({ space: 8 }) {
      Text('−  ' + this.original(point)).fontFamily('monospace').fontSize(13).lineHeight(21)
        .fontColor($r('app.color.wb_danger')).width('100%')
      Divider()
      Text('+  ' + fix.replacement).fontFamily('monospace').fontSize(13).lineHeight(21)
        .fontColor($r('app.color.wb_accent')).width('100%')
    }.padding(12).width('100%').backgroundColor($r('app.color.wb_soft')).borderRadius(12)
    this.hint(fix.reason)
    if (!this.station.candidate) {
      this.hint(this.station.trace ? '仅复查已授权的主源码，原生测试需另行执行。' : '复查只将替换行发送给当前工作站，在内存中检查。')
    }
    Row({ space: 8 }) {
      IBestButton({ text: '放弃', plain: true, buttonSize: 'small', btnBorderRadius: 8,
        disabled: this.station.busy, onBtnClick: () => this.station.discardLine() })
      IBestButton({ text: '继续编辑', plain: true, buttonSize: 'small', btnBorderRadius: 8,
        disabled: this.station.busy, onBtnClick: () => {
          this.draft = fix.replacement;
          this.station.discardLine();
          this.editing = true;
        } })
      Blank()
      if (!this.station.candidate) {
        IBestButton({ text: '发送并复查', buttonSize: 'small', btnBorderRadius: 8,
          color: $r('app.color.wb_action'), disabled: this.station.busy, onBtnClick: () => {
            this.station.inspect('preview', point.line, point.column, fix.replacement);
          } })
      }
    }.width('100%')
  }

  @Builder
  code(value: string) {
    Text(value).fontFamily('monospace').fontSize(13).lineHeight(21).fontColor($r('app.color.wb_text')).width('100%')
  }

  @Builder
  tracePanel(trace: AssertionTrace) {
    if (trace.selected) {
      this.heading('被测实现 · ' + trace.selected.label)
      this.code(trace.assertion)
      Row({ space: 8 }) {
        this.hint('替换行')
        TextInput({ text: this.row }).type(InputType.Number).height(34).fontSize(14).maxLength(5).layoutWeight(1)
          .enabled(!this.station.busy).onChange((value: string) => { this.row = value; })
        this.hint('函数范围 ' + trace.selected.first + ' – ' + trace.selected.last)
      }.width('100%')
      Row() {
        ForEach([0, 2, 5], (n: number) => {
          IBestButton({ text: n ? '前后 ' + n + ' 行' : '仅此行', plain: this.radius !== n, buttonSize: 'small',
            color: $r('app.color.wb_action'), btnBorderRadius: 8, disabled: this.station.busy,
            onBtnClick: () => { this.radius = n; } })
        })
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      IBestButton({ text: '预览发送内容', btnWidth: '100%', btnBorderRadius: 10,
        color: $r('app.color.wb_action'), disabled: this.station.busy || this.desk.chat.running,
        onBtnClick: () => this.station.reviewImplementation(Number(this.row), this.radius) })
    }
    if (!trace.selected || trace.total > 1) {
      this.heading('选择被测实现 · ' + trace.items.length + ' / ' + trace.total)
      ForEach(trace.items, (item: LanguagePoint) => {
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            this.heading(item.label)
            this.hint(item.name + ' · ' + item.line)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          IBestButton({ text: '查看', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => { this.station.chooseImplementation(item); } })
        }.width('100%')
      })
    }
  }

  @Builder
  source(point: LanguagePoint) {
    Row({ space: 6 }) {
      Text(point.name + ' · ' + point.line + ':' + point.column).layoutWeight(1)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      IBestButton({ text: '返回', buttonSize: 'small', plain: true, btnBorderRadius: 8, disabled: this.station.busy,
        onBtnClick: () => { this.station.clearLanguage(); } })
    }.width('100%')
    if (point.code > 0) {
      Text('TS' + point.code + '  ' + point.label).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_danger'))
    }
    if (!this.station.lineFix && !this.station.lineApproval) {
      Text(this.excerpt(point)).fontFamily('monospace').fontSize(13).lineHeight(21).padding(12)
        .width('100%').fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
    }
    if (this.station.canTrace(point) && !this.editing) {
      if (this.station.caseHistory?.change) {
        this.hint('追踪使用当前工程源码，未叠加历史候选变更。')
      }
      IBestButton({ text: '追踪被测实现', btnWidth: '100%', btnBorderRadius: 10, color: $r('app.color.wb_action'),
        disabled: this.station.busy, onBtnClick: () => { this.station.traceFailure(); } })
    }
    if (this.station.atFailure(point) && !this.editing && !this.station.trace) {
      this.hint('将用例序号、错误类别、路径、位置和当前测试行加入草稿。请核对后发送。')
      IBestButton({ text: '生成分析草稿', buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_action'),
        disabled: this.station.busy || this.desk.chat.running, onBtnClick: async () => {
          if (await this.station.draftFailure()) this.backToChat();
        } })
    }
    if (this.station.lineApproval) {
      this.shareLine(this.station.lineApproval)
    } else if (this.station.lineFix) {
      this.compareLine(point, this.station.lineFix)
    } else if (this.editing) {
      this.heading('修订第 ' + point.line + ' 行')
      TextArea({ text: this.draft }).fontFamily('monospace').fontSize(14).maxLength(512).height(84)
        .enabled(!this.approve && !this.station.busy).onChange((value: string) => {
          this.draft = value;
          this.station.report = undefined;
          this.station.candidate = '';
        })
      if (this.approve) {
        this.hint(this.station.trace ? '将这一行发送到工作站，仅复查已授权的主源码。' : '将这一行发送给当前工作站，在内存中复查全部授权源码。不会写入磁盘。')
      }
      Row({ space: 10 }) {
        IBestButton({ text: this.approve ? '返回修改' : '取消', buttonSize: 'small', plain: true, btnBorderRadius: 8,
          disabled: this.station.busy, onBtnClick: () => {
            if (this.approve) this.approve = false;
            else this.selectPoint();
            this.station.report = undefined;
            this.station.candidate = '';
          } })
        Blank()
        if (!this.station.candidate) {
          IBestButton({ text: this.approve ? '确认发送并复查' : '复查修改', buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy || this.draft === this.original(point), onBtnClick: () => {
              if (!this.approve) this.approve = true;
              else {
                this.approve = false;
                this.station.inspect('preview', point.line, point.column, this.draft);
              }
            } })
        }
      }.width('100%')
    } else if (this.station.trace) {
      this.tracePanel(this.station.trace)
    } else {
      Row({ space: 8 }) {
        this.hint('行')
        TextInput({ text: this.row }).type(InputType.Number).height(34).fontSize(14).maxLength(5).layoutWeight(1)
          .enabled(!this.station.busy).onChange((value: string) => {
            this.row = value;
            if (this.station.report?.action === 'rename') this.station.report = undefined;
          })
        this.hint('列')
        TextInput({ text: this.col }).type(InputType.Number).height(34).fontSize(14).maxLength(5).layoutWeight(1)
          .enabled(!this.station.busy).onChange((value: string) => {
            this.col = value;
            if (this.station.report?.action === 'rename') this.station.report = undefined;
          })
        IBestButton({ text: '跳转', buttonSize: 'small', plain: true, btnBorderRadius: 8, disabled: this.station.busy,
          onBtnClick: () => {
            const next: LanguagePoint = { name: point.name, line: Number(this.row), column: Number(this.col), code: 0, label: '' };
            this.station.jump(next);
          } })
      }.width('100%')
      Row() {
        this.navigate('定义', 'definition')
        this.navigate('引用', 'references')
        this.navigate('实现', 'implementation')
        this.navigate('说明', 'hover')
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      if (this.station.catalog?.renamePreview) {
        Row({ space: 8 }) {
          TextInput({ text: this.newName, placeholder: '光标处符号的新名称' })
            .fontSize(14).height(36).maxLength(64).layoutWeight(1).enabled(!this.station.busy)
            .onChange((value: string) => {
              this.newName = value;
              if (this.station.report?.action === 'rename') this.station.report = undefined;
            })
          IBestButton({ text: '预览重命名', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.busy || !this.newName, color: $r('app.color.wb_action'),
            onBtnClick: () => { this.station.inspect('rename', Number(this.row), Number(this.col), this.newName); } })
        }.width('100%')
      }
      if (point.code > 0) {
        IBestButton({ text: '生成修复建议', btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10,
          disabled: this.station.busy || this.desk.chat.running, onBtnClick: () => this.station.reviewLine() })
      }
      IBestButton({ text: '修订第 ' + point.line + ' 行', btnWidth: '100%', plain: true, btnBorderRadius: 10,
        disabled: this.station.busy || this.original(point).length > 512, onBtnClick: () => {
          this.editing = true;
          this.station.report = undefined;
        } })
    }
  }

  private async grant(): Promise<void> {
    if (await this.station.grantCode(this.granting, this.includeLines)) this.granting = '';
  }

  private chat(): void {
    if (!this.desk.chat.draft) {
      this.desk.chat.draft = this.desk.destination ?
        '请先用 lsp 检查工作站代码，再根据诊断查询相关定义，给出最小修复建议。不要修改文件。' : '分析工作站代码';
    }
    this.backToChat();
  }

  @Builder
  codeAccess() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        this.heading('Agent 代码分析')
        Blank()
        if (this.desk.codeAccess) {
          IBestButton({ text: '撤销授权', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            onBtnClick: () => this.desk.revokeCode() })
        } else if (!this.granting || this.granting !== this.station.catalog?.revision) {
          IBestButton({ text: '授权分析', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.busy || !this.desk.ready || this.desk.chat.running, onBtnClick: () => {
              this.includeLines = false;
              this.granting = this.station.catalog?.revision ?? '';
            } })
        }
      }.width('100%')
      if (this.desk.codeAccess) {
        this.hint(this.desk.codeAccess + ' · 仅当前前台会话有效')
        IBestButton({ text: '去对话分析', color: $r('app.color.wb_action'), btnWidth: '100%', btnBorderRadius: 10, onBtnClick: () => this.chat() })
      } else if (this.granting && this.granting === this.station.catalog?.revision) {
        this.heading((this.station.active?.title ?? '') + ' · ' + this.granting.slice(0, 8))
        this.hint(this.desk.destination ? this.desk.chat.model + ' · ' + this.desk.destination : '本地演示 · 不调用在线模型')
        this.hint('允许模型重复查询清单内的 .ets 和 .ts 文件，获取相对路径、位置、诊断与符号说明，可能含注释和代码片段。')
        Row() {
          this.heading('附带诊断命中行')
          Blank()
          IBestSwitch({ value: this.includeLines, switchSize: 21, activeColor: $r('app.color.wb_action'),
            onChange: () => { if (!this.station.busy) this.includeLines = !this.includeLines; } })
        }.width('100%')
        this.hint(this.includeLines ? '每次诊断最多附带前 3 处源码，每行最多 180 字符。请先确认没有敏感信息。' :
          '默认不附带源码行。此授权不包含执行命令或修改文件。')
        this.hint('切换会话或退到后台即失效。撤销不会收回已发送的内容。')
        Row({ space: 12 }) {
          IBestButton({ text: '取消', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => { this.granting = ''; } })
          IBestButton({ text: '确认授权', color: $r('app.color.wb_action'), buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => { this.grant(); } })
        }.width('100%').justifyContent(FlexAlign.End)
      } else {
        this.hint('让模型检查类型错误、查找定义和引用，给出修复建议。')
      }
    }.width('100%').padding(14).borderRadius(12).backgroundColor($r('app.color.wb_soft'))
      .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      if (this.reviewing && this.station.delivery) {
        DeliveryPanel({ item: this.station.delivery, station: this.station, closeReview: () => { this.reviewing = false; } })
      } else if (this.station.group) {
        StationGroupPanel({ group: this.station.group, desk: this.desk, station: this.station,
          scrollTop: () => this.scrollTop() })
      } else if (this.station.caseTargets.length) {
        Row() {
          this.heading('选择修复目标')
          Blank()
          IBestButton({ text: '返回列表', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            disabled: this.station.busy, onBtnClick: () => { this.station.clearLanguage(); this.reselectCases(); } })
        }.width('100%')
        this.hint('每条断言选一处实现，关闭开关可排除。相同目标行合并，取共同范围。')
        ForEach(this.station.caseTargets, (choice: CaseTarget) => {
          CaseTargetCard({ choice, busy: this.station.busy })
        }, (choice: CaseTarget) => String(choice.index))
        IBestButton({ text: '核对所选片段', btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 10,
          disabled: this.station.busy, onBtnClick: async () => {
            await this.station.reviewCaseTargets();
            this.scrollTop();
          } })
      } else if (this.choosing && this.station.report) {
        GroupChooser({ report: this.station.report, station: this.station, cancel: () => { this.choosing = false; } })
      } else if (this.station.point) {
        // 跳转到另一处时连同坐标、诊断和编辑回调一起重建。
        ForEach([this.station.point], (position: LanguagePoint) => {
          this.source(position)
        }, (position: LanguagePoint) => JSON.stringify(position))
      } else {
        Row({ space: 8 }) {
          this.heading('代码诊断')
          Blank()
          IBestButton({ text: this.station.busy ? '请稍候' : '开始检查', buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy || !this.station.hasSources(), onBtnClick: () => { this.station.inspect('diagnostics'); } })
        }.width('100%')
        if (!this.station.hasSources()) { this.hint('清单中没有源码，请核对工作站的授权目录和扩展名。') }
        this.hint('手动检查和定位只在设备与工作站之间进行。')
        if (this.station.delivery && !this.station.report) {
          Row({ space: 8 }) {
            Column({ space: 4 }) {
              this.heading('最近复查 · ' + this.station.delivery.change.files.length + ' 个文件')
              this.hint('变更集 ' + this.station.delivery.id.slice(0, 12))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            IBestButton({ text: '审阅交付', buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_action'),
              disabled: this.station.busy, onBtnClick: () => { this.reviewing = true; } })
          }.width('100%').padding(12).borderRadius(12).backgroundColor($r('app.color.wb_tint'))
        }
        if (this.station.hasSources()) { this.codeAccess() }
      }
      if (!this.reviewing && !this.choosing && !this.station.group && this.station.report) { this.results(this.station.report) }
      if (!this.reviewing && !this.choosing && !this.station.group && !this.station.caseTargets.length && !this.station.point) {
        this.heading('浏览源码')
        ForEach(this.station.catalog?.files, (file: StationFile) => {
          if (file.name.endsWith('.ts') || file.name.endsWith('.ets')) {
            Row() {
              Text(file.name).fontSize(14).layoutWeight(1).fontColor($r('app.color.wb_text'))
              IBestButton({ text: '查看', plain: true, buttonSize: 'small', btnBorderRadius: 8,
                disabled: this.station.busy, onBtnClick: () => this.open(file) })
            }.width('100%')
          }
        })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}
