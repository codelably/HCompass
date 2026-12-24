import { util } from '@kit.ArkTS';
import { BranchRun, BranchCandidate } from './Repair';
import { Workspace } from './Workspace';
import { JobGroup, JobStep } from './Jobs';
import { DocumentText, textDigest } from './SessionTools';
import { StationFile, stationFiles, StationRequest, stationJob, StationJob, stationText, stationTitle, stationSummary, validWorkstationArgs, workstationRecord } from './Workstation';
import { IBestButton, IBestField, IBestFieldValueType } from '@ibestservices/ibest-ui-v2';
import { McpClient, McpEndpoint, Outbound } from '@codelably/harness';
import { RequestSignal } from '@codelably/harness-llm';

interface ReviewInput { changeId: string; }
interface FileSelection { name: string; sha256: string; offset: number; }
interface StageInput { change: string; }

@ComponentV2
export struct RemotePanel {
  @Require @Param session: string;
  @Require @Param desk: Workspace;
  @Local private bindable: boolean = false;
  @Local private choices: BranchRun[] = [];
  @Local private branch: BranchRun | undefined = undefined;
  @Local private option: number = -1;
  @Local private receiptNote: string = '';
  @Require @Param endpoint: McpEndpoint;
  @Local private tools: string[] = [];
  @Local private selected: string = '';
  @Local private input: string = '{}';
  @Local private preview: string = '';
  @Local private status: string = '';
  @Local private busy: boolean = false;
  private receiptBody: string = '';
  private client?: McpClient;
  private task: RequestSignal = new RequestSignal();
  private decide?: (ok: boolean) => void;

  @Local private catalog: StationFile[] = [];
  @Local private matching: string[] = [];
  @Local private recent: StationRequest[] = [];
  @Local private job: StationJob | undefined = undefined;
  @Local private showRaw: boolean = false;
  @Local private expanded: boolean = false;
  private scroll: Scroller = new Scroller();

  @Monitor('session')
  resetSession(): void {
    this.decide?.(false);
    this.task.cancel();
    this.client?.disconnect();
    this.task = new RequestSignal();
    this.pick();
    this.tools = [];
    this.recent = [];
    this.selected = '';
    this.preview = '';
  }

  private choose(name: string, input: string = ''): void {
    this.pick();
    this.selected = name;
    this.input = input || (name === 'hcompass_build' || name === 'hcompass_test' ?
      '{"requestId":"manual_' + util.generateRandomUUID() + '","delaySeconds":0}' :
      name === 'hcompass_cancel' ? '{"jobId":null}' : name === 'hcompass_result' && this.recent.length ?
      '{"requestId":"' + this.recent[0].requestId + '"}' :
      this.endpoint.url === 'https://learn.microsoft.com/api/mcp' && name === 'microsoft_docs_search' ?
        '{"query":"Azure Functions overview"}' :
        this.endpoint.url === 'https://learn.microsoft.com/api/mcp' && name === 'microsoft_docs_fetch' ?
          '{"url":"https://learn.microsoft.com/en-us/azure/azure-functions/functions-overview"}' :
          this.endpoint.url === 'https://learn.microsoft.com/api/mcp' && name === 'microsoft_code_sample_search' ?
            '{"query":"Azure Functions HTTP trigger","language":"typescript"}' : '{}');
  }

  private confirm(text: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => this.decide?.(false), 60000);
      this.decide = (ok: boolean) => {
        clearTimeout(timer);
        this.preview = '';
        this.decide = undefined;
        resolve(ok);
      };
      this.preview = text;
      this.scroll.scrollTo({ xOffset: 0, yOffset: 0 });
    });
  }

  private async copyFile(file: StationFile): Promise<void> {
    const client = this.client;
    const session = this.desk.chat.session;
    const signal = this.task;
    if (!client || this.busy || !this.catalog.includes(file)) return;
    this.busy = true;
    const url = this.endpoint.url;
    this.status = '';
    try {
      const granted = await this.confirm(url + '\n分段读取并导入本会话\n' + file.name + '\nSHA-256 ' +
        file.sha256 + '\n不会覆盖同名副本。若已授权会话读取，模型也能读取新副本。');
      if (!granted) return;
      const expires = Date.now() + 60000;
      const valid = (): boolean => Date.now() < expires && !signal.isCancelled() && session === this.desk.chat.session &&
        url === this.endpoint.url && this.client === client && this.catalog.includes(file);
      const body = await stationText(file, (offset: number): Promise<string> => {
        const selection: FileSelection = { name: file.name, sha256: file.sha256, offset };
        const input = JSON.stringify(selection);
        return client.call('hcompass_workspace', input, async (request: Outbound): Promise<boolean> =>
          valid() && request.url === url && request.tool === 'hcompass_workspace' && request.input === input, signal);
      }, textDigest);
      if (!valid()) throw new Error('Expired');
      const copy: DocumentText = { name: file.name, text: body };
      this.desk.importProject(session, [copy]);
      this.matching = this.matching.concat([file.name]);
      this.status = '已校验并导入 ' + file.name + '，可在文件与记忆中查看。';
    } catch (error) {
      if (!signal.isCancelled()) {
        this.status = (error as Error).message === 'Version changed' ? '文件版本已变化，请重新获取清单。' :
          '未导入。请核对文件内容、同名副本、容量和网络后重新连接。';
        this.catalog = [];
      }
    } finally { this.busy = false; }
  }

  @Builder
  stationActions() {
    if (this.recent.length && this.tools.includes('hcompass_result')) {
      Row() {
        Text('本会话最近提交').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Blank()
        if (this.recent.length > 2) {
          Text(this.expanded ? '收起' : '全部 ' + this.recent.length).fontSize(14).fontColor($r('app.color.wb_accent'))
            .padding(8).onClick(() => { this.expanded = !this.expanded; })
        }
      }.width('100%')
      ForEach(this.recent.slice(0, this.expanded ? 10 : 2), (item: StationRequest) => {
        Row({ space: 8 }) {
          Column({ space: 5 }) {
            Text(stationTitle(item.tool)).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
            Text(item.requestId).fontSize(12).fontColor($r('app.color.wb_muted'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          IBestButton({ text: '查状态', buttonSize: 'small', plain: true, btnBorderRadius: 8,
            color: $r('app.color.wb_accent'), disabled: this.busy, onBtnClick: () => {
              this.choose('hcompass_result', '{"requestId":"' + item.requestId + '"}');
              this.run(false);
            } })
        }.padding(12).borderRadius(10).backgroundColor($r('app.color.wb_soft')).width('100%')
      })
    }
    if (this.tools.length) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.tools, (name: string) => {
          Row() {
            IBestButton({ text: stationTitle(name), btnBorderRadius: 8, plain: name !== this.selected,
              color: $r('app.color.wb_action'), disabled: this.busy, onBtnClick: () => this.choose(name) })
          }.margin({ right: 8, bottom: 8 })
        })
      }.width('100%')
    }
  }

  @Builder
  stationResults() {
    if (this.job && this.tools.includes('hcompass_cancel') &&
      (this.job.state === 'running' || this.job.state === 'queued')) {
      IBestButton({ text: this.job.state === 'running' ? '请求停止' : '取消排队', plain: true,
        btnBorderRadius: 8, disabled: this.busy, onBtnClick: () => {
          const job = this.job;
          if (!job) return;
          this.choose('hcompass_cancel', '{"jobId":' + job.jobId + ',"requestId":"' + job.requestId + '"}');
          this.run(false);
        } })
    }
    ForEach(this.catalog, (file: StationFile) => {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text(file.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
          Text(this.desk.names.includes(file.name) ?
            (this.matching.includes(file.name) ? '副本一致' : '同名副本有差异，保留本地内容') :
            'SHA-256 · ' + file.sha256.slice(0, 12)).fontSize(12).fontColor($r('app.color.wb_muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        IBestButton({ text: '导入', buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_accent'),
          disabled: this.busy || !file.length || this.desk.names.includes(file.name),
          onBtnClick: () => { this.copyFile(file); } })
      }.width('100%').padding(12).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
    })
  }

  aboutToDisappear(): void {
    this.decide?.(false);
    this.task.cancel();
    this.client?.disconnect();
  }

  private pick(run?: BranchRun, index: number = -1): void {
    this.catalog = [];
    this.job = undefined;
    this.branch = run;
    this.option = index;
    this.bindable = false;
    this.status = '';
    this.receiptNote = '';
    this.receiptBody = '';
  }

  private reviewInput(): string {
    if (this.branch) {
      this.desk.candidateSet(this.branch, this.option, this.endpoint.url);
      const target: ReviewInput = { changeId: this.branch.options[this.option].changeId };
      return JSON.stringify(target);
    }
    const input: ReviewInput = { changeId: this.desk.currentChangeId() };
    return JSON.stringify(input);
  }

  private stageInput(): string {
    const patch = this.desk.lastPatch();
    if (!patch) throw new Error('Missing patch');
    const input: StageInput = { change: JSON.stringify(this.branch ? this.desk.candidateSet(this.branch, this.option, this.endpoint.url) : this.desk.exportPatch(patch.operation)) };
    const text = JSON.stringify(input);
    if (text.length > 8192 || new util.TextEncoder().encodeInto(text).length > 16000) throw new Error('Oversized');
    return text;
  }

  private async run(discover: boolean): Promise<void> {
    if (this.busy) return;
    const signal = this.task;
    const session = this.desk.chat.session;
    const url = this.endpoint.url;
    this.busy = true;
    this.job = undefined;
    this.showRaw = false;
    this.catalog = [];
    this.receiptBody = '';
    this.bindable = false;
    this.receiptNote = '';
    this.status = '';
    try {
      if (discover) {
        this.pick();
        this.choices = this.desk.branchHistory().filter((run: BranchRun) => run.source.station === this.endpoint.url &&
          this.desk.canChoose(run) && run.options.some((item: BranchCandidate) => !!item.changeId));
        this.client?.disconnect();
        this.tools = [];
        this.client = new McpClient(this.endpoint);
        this.selected = '';
        const tools = await this.client.discover(signal);
        if (signal.isCancelled()) return;
        this.tools = tools;
        this.recent = this.desk.recentStation(url);
        if (!this.tools.length) this.status = '未发现宿主允许的工具。';
      } else if (this.client && this.selected) {
        if (this.selected === 'hcompass_stage' || this.selected === 'hcompass_review') {
          try { this.input = this.selected === 'hcompass_review' ? this.reviewInput() : this.stageInput(); }
          catch (err) {
            this.status = '没有可核对的变更集，或参数超过大小限制。请核对最近一次多文件修改。';
            return;
          }
        }
        try {
          const args = JSON.parse(this.input) as Record<string, string | number>;
          if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error('Invalid object');
          if (!['hcompass_workspace', 'hcompass_review', 'hcompass_stage'].includes(this.selected) &&
            !validWorkstationArgs(this.selected, args, true)) throw new Error('Invalid arguments');
        } catch (error) {
          this.status = '请检查参数格式和任务编号，尚未发送请求。';
          return;
        }
        const output = await this.client.call(this.selected, this.input, (request: Outbound) => {
          const extra = request.tool === 'hcompass_cancel' && request.input.includes('requestId') ?
            '\n排队任务将直接取消。运行中会等待当前子进程结束，跳过后续处理。' : '';
          const detail = request.tool === 'hcompass_stage' ?
            JSON.stringify(JSON.parse((JSON.parse(request.input) as StageInput).change), null, 2) : request.input;
          return this.confirm(request.url + '\n' + request.tool + '\n' + detail + extra).then((ok: boolean) => {
            if (!ok || signal.isCancelled() || session !== this.desk.chat.session || request.url !== this.endpoint.url) return false;
            try {
              if (request.tool === 'hcompass_stage') return request.input === this.stageInput();
              if (request.tool === 'hcompass_review') return request.input === this.reviewInput();
              if (request.tool === 'hcompass_build' || request.tool === 'hcompass_test') {
                this.desk.rememberStation(session, url, request.tool, request.input);
                this.recent = this.desk.recentStation(url);
              }
              return true;
            } catch (error) { return false; }
          });
        }, signal);
        if (signal.isCancelled() || this.desk.chat.session !== session) return;
        if (this.selected === 'hcompass_workspace') {
          this.catalog = stationFiles(output);
          this.matching = this.catalog.filter((file: StationFile) => this.desk.names.includes(file.name) &&
            textDigest(this.desk.readDocument(file.name)) === file.sha256).map((file: StationFile) => file.name);
          this.status = '项目文件 · ' + this.catalog.length + ' 项';
          return;
        }
        this.status = output;
        if (['hcompass_build', 'hcompass_test', 'hcompass_result', 'hcompass_cancel'].includes(this.selected)) {
          this.job = stationJob(output);
        }
        const receipt = workstationRecord(this.endpoint.url, this.status);
        if (this.selected === 'hcompass_review' && this.branch && receipt?.changeId === this.branch.options[this.option].changeId) {
          this.receiptBody = this.status;
          this.status = receipt?.detail ?? '';
        } else if (this.selected === 'hcompass_review' && !this.branch && receipt?.changeId && receipt.changeId === this.desk.currentChangeId()) {
          this.receiptBody = this.status;
          this.status = receipt.detail;
          this.bindable = true;
        } else {
          this.bindable = this.selected === 'hcompass_result' && !!receipt && !receipt.changeId;
        }
      }
    } catch (err) {
      if (signal.isCancelled()) return;
      if ((err as Error).message === 'Denied') {
        this.status = '未发送。若输入任务参数，请核对请求编号和当前会话。';
        return;
      }
      this.tools = [];
      this.selected = '';
      this.status = discover ? '连接失败，请核对地址、证书与网络。' :
        this.recent.length ? '连接中断。重新连接后从最近提交查状态，请勿重复提交。' :
          '未取得结果。请先在工作站核对已发送的请求。';
    } finally { this.busy = false; }
  }

  build() {
    Scroll(this.scroll) {
      Column({ space: 14 }) {
        Text(this.endpoint.url).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Text((this.endpoint.credential ? '连接时发送客户端版本和宿主配置的凭据。' : '匿名连接，仅使用公开查询。') + '调用只发送下方参数，不附加会话历史。')
          .lineHeight(22).fontSize(14).fontColor($r('app.color.wb_muted'))
        if (this.preview) {
          Text('确认向以下服务发送参数？').fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
          Text(this.preview).fontSize(15).fontColor($r('app.color.wb_text')).padding(12)
            .backgroundColor($r('app.color.wb_soft')).borderRadius(9)
          Row({ space: 12 }) {
            IBestButton({ text: '取消', plain: true, btnBorderRadius: 8, onBtnClick: () => this.decide?.(false) })
            IBestButton({ text: '确认发送', btnBorderRadius: 8, color: $r('app.color.wb_action'),
              onBtnClick: () => this.decide?.(true) })
          }
        } else {
          IBestButton({ text: this.tools.length ? '重新连接' : '连接并发现工具', btnBorderRadius: 8, plain: true, color: $r('app.color.wb_accent'),
            disabled: this.busy, onBtnClick: () => { this.run(true); } })
          this.stationActions()
          if (this.selected) {
            if (this.selected.startsWith('hcompass_')) {
              Text(this.selected).fontSize(13).fontColor($r('app.color.wb_muted'))
            }
            if (this.choices.length && (this.selected === 'hcompass_review' || this.selected === 'hcompass_stage')) {
              Text('选择验证对象').fontSize(16).fontColor($r('app.color.wb_text'))
              IBestButton({ text: '当前副本', btnBorderRadius: 8, plain: !!this.branch, disabled: this.busy,
                onBtnClick: () => this.pick() })
              ForEach(this.choices, (run: BranchRun) => {
                ForEach(run.options, (item: BranchCandidate, i: number) => {
                  if (item.changeId) {
                    IBestButton({ text: (i === 0 ? '方案 A' : '方案 B') + ' · ' + item.changeId.slice(0, 12),
                      plain: this.branch?.id !== run.id || this.option !== i, btnBorderRadius: 8, disabled: this.busy,
                      onBtnClick: () => this.pick(run, i) })
                  }
                })
              })
            }
            if (this.selected === 'hcompass_workspace') {
              Text('仅获取工作站选定的文件名及版本，导入内容时单独确认。')
                .lineHeight(22).fontSize(14).fontColor($r('app.color.wb_muted'))
            } else if (this.selected === 'hcompass_review') {
              Text('查询所选变更集的隔离验证结果。仅发送变更集摘要，需先由开发机操作者审阅并运行验证。')
                .lineHeight(22).fontSize(14).fontColor($r('app.color.wb_muted'))
            } else if (this.selected === 'hcompass_stage') {
              Text('预览所选变更集。确认后会发送文件名、修改前后片段与全文摘要，仅暂存待审，不会应用或构建。')
                .lineHeight(22).fontSize(14).fontColor($r('app.color.wb_muted'))
            } else {
              if (this.selected === 'hcompass_cancel') {
                Text('填写排队任务编号。运行中的任务请先查询结果，再点「请求停止」。')
                  .lineHeight(21).fontSize(14).fontColor($r('app.color.wb_muted'))
              }
              IBestField({ showLabel: false, value: this.input, placeholder: '参数 JSON 对象', disabled: this.busy,
              onChange: (v: IBestFieldValueType) => { this.input = v.toString(); } })
            }
            IBestButton({ text: this.selected === 'hcompass_workspace' ? '获取清单' : '预览调用', btnBorderRadius: 8, disabled: this.busy, color: $r('app.color.wb_action'),
              onBtnClick: () => { this.run(false); } })
          }
        }
        if (this.job && !this.preview) {
          Column({ space: 10 }) {
            Text(stationSummary(this.job, this.status)).fontSize(15).lineHeight(24).fontColor($r('app.color.wb_text'))
            Row({ space: 12 }) {
              if (this.tools.includes('hcompass_result') && ['queued', 'running', 'stopping'].includes(this.job.state)) {
                IBestButton({ text: '刷新状态', buttonSize: 'small', plain: true,
                  color: $r('app.color.wb_accent'), btnBorderRadius: 8, disabled: this.busy, onBtnClick: () => {
                    if (!this.job) return;
                    this.choose('hcompass_result', '{"requestId":"' + this.job.requestId + '"}');
                    this.run(false);
                  } })
              }
              IBestButton({ text: this.showRaw ? '收起回执' : '查看原始回执', buttonSize: 'small',
                btnBorderRadius: 8, plain: true, onBtnClick: () => { this.showRaw = !this.showRaw; } })
            }
            if (this.showRaw) {
              Text(this.status).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
                .copyOption(CopyOptions.InApp)
            }
          }.padding(14).width('100%').alignItems(HorizontalAlign.Start).borderRadius(10)
            .backgroundColor($r('app.color.wb_soft'))
        } else if (this.status && !this.preview) {
          Text(this.status).fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text'))
        }
        if (!this.preview) { this.stationResults() }
        if (this.branch && this.receiptBody && this.status && !this.busy) {
          IBestButton({ text: '关联到候选方案', btnBorderRadius: 8, plain: true, onBtnClick: () => {
            if (!this.branch) return;
            try {
              const updated = this.desk.bindCandidate(this.branch, this.option, this.endpoint.url, this.receiptBody);
              this.choices = this.desk.branchHistory().filter((entry: BranchRun) =>
                this.choices.some((old: BranchRun) => old.id === entry.id));
              this.pick(updated, this.option);
              this.status = '已保存到方案记录，未更改当前副本。';
            } catch (err) { this.status = '未关联，请核对工作站、提交、候选变更集和回执时间。'; this.receiptBody = ''; }
          } })
        }
        if (this.bindable && this.status) {
          Text('核对版本后，选择本会话的已完成任务留存证据。')
            .fontSize(14).fontColor($r('app.color.wb_muted'))
          if (!this.desk.groups.some((item: JobGroup) => item.steps.every((step: JobStep) => step.status === 'completed'))) {
            Text('当前会话暂无已完成任务。').fontSize(14).fontColor($r('app.color.wb_muted'))
          }
          ForEach(this.desk.groups.filter((group: JobGroup) => group.steps.every((s: JobStep) => s.status === 'completed')),
            (group: JobGroup) => {
              IBestButton({ text: (group.roundtable?.changeId ? '会审 ' + group.roundtable.changeId.slice(0, 8) : '关联') + ' · ' + new Date(group.created).toLocaleString(), buttonSize: 'small', plain: true,
                btnBorderRadius: 8, color: $r('app.color.wb_action'), onBtnClick: () => {
                  try {
                    this.desk.linkReceipt(group, this.endpoint.url, this.selected === 'hcompass_review' ? this.receiptBody : this.status);
                    this.receiptNote = '已关联，可在任务进度查看。';
                  } catch (err) { this.receiptNote = '未保存，请检查是否重复或达到 8 条上限。'; }
                } })
            })
          if (this.desk.autoRepairId) {
            Text('变更集 ' + this.desk.autoRepairId.slice(0, 12) + ' · 关联原任务的单测或构建失败回执将生成一次建议')
              .fontSize(14).fontColor($r('app.color.wb_accent'))
            IBestButton({ text: '撤销一次性授权', buttonSize: 'small', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.revokeNext() })
          }
          if (this.desk.autoRepairNotice) {
            Text(this.desk.autoRepairNotice).fontSize(14).fontColor($r('app.color.wb_text'))
            if (this.desk.chat.running) {
              IBestButton({ text: '停止生成', buttonSize: 'small', btnBorderRadius: 8, plain: true, onBtnClick: () => this.desk.cancelRepair() })
            }
          }
          if (this.receiptNote) { Text(this.receiptNote).fontSize(14).fontColor($r('app.color.wb_accent')) }
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }
}
