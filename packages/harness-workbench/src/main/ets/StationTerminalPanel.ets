import { StationPolicyView } from './StationPolicyView';
import { IBestButton, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { ProjectStation, TerminalFrame } from './ProjectStation';

@ComponentV2
export struct StationTerminalPanel {
  @Require @Param station: ProjectStation;
  @Local private pending: string = '';
  @Local private line: string = '';
  private approval: string = '';
  private output: Scroller = new Scroller();

  aboutToAppear(): void {
    this.station.terminalVisible = true;
  }

  aboutToDisappear(): void {
    this.station.terminalVisible = false;
  }

  @Monitor('station.terminalText')
  tail(): void {
    if (this.station.terminalFollow) this.output.scrollEdge(Edge.Bottom);
  }

  private status(frame: TerminalFrame): string {
    if (frame.state === 'starting') return '等待就绪';
    if (frame.state === 'ready') return '可输入';
    if (frame.state === 'waiting') return '等待程序响应';
    if (frame.state === 'stopping') return '正在关闭';
    if (frame.reason === 'cleanup') return '回收异常';
    if (this.station.catalog?.isolation && (frame.exitCode === 126 || frame.exitCode === 3221225540)) return '资源超限';
    if (frame.reason === 'idle') return '空闲回收';
    if (frame.reason === 'lifetime') return '已到时限';
    if (frame.reason === 'closed') return '已关闭';
    if (frame.reason === 'startup') return '启动超时';
    return frame.exitCode === null ? '已中断' : '已退出 · ' + frame.exitCode;
  }

  private request(action: string, text: string = ''): void {
    const current = this.station.terminal;
    this.approval = action === 'open' ? (this.station.catalog?.revision ?? '') :
      (action === 'stop' ? current?.id ?? '' : current?.id + '/' + current?.sequence);
    this.station.terminalVisible = false;
    this.line = text;
    this.pending = action;
  }

  private confirm(): void {
    const action = this.pending;
    this.pending = '';
    this.station.terminalVisible = true;
    this.station.control(action, this.line, this.approval);
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  private title(): string {
    if (this.pending === 'open') return '在开发机启动终端？';
    if (this.pending === 'stop') return '关闭当前终端？';
    if (this.pending === 'release') return '归还输入权？';
    return '发送以下输入？';
  }

  private confirmLabel(): string {
    if (this.pending === 'open') return '确认启动';
    if (this.pending === 'stop') return '确认关闭';
    if (this.pending === 'release') return '确认归还';
    return '确认发送';
  }

  @Builder
  approve() {
    Column({ space: 12 }) {
      Text(this.title())
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      if (this.pending === 'open') {
        this.hint('版本 ' + this.approval.slice(0, 12) +
          (this.station.catalog?.isolation ? '。' : '。程序使用开发机账号权限。') + '终端输出会传到此设备，离开页面后进程继续运行。')
      } else if (this.pending === 'release') {
        this.hint('允许宿主再次请求逐条审批。已失效的输入不会补发。')
      } else if (this.pending === 'send') {
        Text(this.line).fontFamily('monospace').fontSize(15).fontColor($r('app.color.wb_accent'))
        this.hint(this.station.catalog?.isolation ? '将这行内容和回车发送给当前副本中的程序。' :
          '将这行内容和回车发送给当前程序。执行结果可能改变开发机上的文件。')
      } else {
        this.hint('正在进行的操作可能中断，已写入的内容不会撤销。')
      }
      Row({ space: 10 }) {
        IBestButton({ text: '返回', plain: true, btnBorderRadius: 8, btnWidth: '100%',
          onBtnClick: () => { this.pending = ''; this.station.terminalVisible = true; } }).layoutWeight(1)
        IBestButton({ text: this.confirmLabel(),
          btnWidth: '100%', btnBorderRadius: 8, disabled: this.station.busy,
          color: this.pending === 'stop' ? $r('app.color.wb_danger') : $r('app.color.wb_action'),
          onBtnClick: () => this.confirm() }).layoutWeight(2)
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(12).backgroundColor($r('app.color.wb_soft'))
  }

  @Builder
  consoleView() {
    Column({ space: 8 }) {
      Row() {
        Text(this.station.terminal?.manual ? 'PTY · 人工接管' : 'PTY').fontFamily('monospace').fontSize(12).fontColor('#B9C5D8')
        Blank()
        if (this.station.terminalTrimmed) { Text('已省略较早输出').fontSize(12).fontColor('#B9C5D8') }
      }.width('100%')
      Scroll(this.output) {
        Text(this.station.terminalText || '等待输出…').fontFamily('monospace').fontSize(13).lineHeight(20)
          .fontColor('#E7EDF8').width('100%').wordBreak(WordBreak.BREAK_ALL)
      }.height(120).align(Alignment.TopStart).width('100%')
    }.width('100%').padding(14).borderRadius(12).backgroundColor('#18212E')
    if (this.station.terminal?.state !== 'exited' || this.station.terminal?.more) {
      Row({ space: 6 }) {
        IBestButton({ text: this.station.terminalFollow ? '暂停跟随' : '继续跟随', plain: true,
          btnBorderRadius: 8, buttonSize: 'small', onBtnClick: () => {
            this.station.terminalFollow = !this.station.terminalFollow;
            if (this.station.terminalFollow) this.output.scrollEdge(Edge.Bottom);
          } })
        Blank()
        if (this.station.terminal?.state !== 'exited') {
          IBestButton({ text: '关闭终端', buttonSize: 'small', btnBorderRadius: 8, plain: true,
            color: $r('app.color.wb_danger'), disabled: this.station.terminal?.state === 'stopping',
            onBtnClick: () => this.request('stop') })
        }
      }.width('100%')
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        IBestIcon({ name: 'desktop-o', iconSize: 18, color: $r('app.color.wb_accent') })
        Text(this.station.catalog?.terminal?.title).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
        if (this.station.terminal) {
          Text(this.status(this.station.terminal)).fontColor($r('app.color.wb_accent')).fontSize(13)
        }
      }.width('100%')
      if (this.station.catalog?.isolation) {
        StationPolicyView({ policy: this.station.catalog.isolation })
      }
      this.hint('无输入 ' + this.station.catalog?.terminal?.idleSeconds + ' 秒后回收，最长运行 ' +
        this.station.catalog?.terminal?.lifetimeSeconds + ' 秒。')
      if (this.pending) {
        this.approve()
      } else {
        if (this.station.terminal) { this.consoleView() }
        if (this.station.catalog?.terminal?.handoff && this.station.terminal &&
          !['stopping', 'exited'].includes(this.station.terminal.state)) {
          Row({ space: 10 }) {
            Text(this.station.terminal.manual ? '仅你可输入，已提交的任务继续运行。' : '宿主请求输入时仍需逐条审批。')
              .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).layoutWeight(1)
            IBestButton({ text: this.station.terminal.manual ? '归还输入权' : '人工接管', buttonSize: 'small',
              btnBorderRadius: 8, disabled: this.station.busy, onBtnClick: () => {
                const frame = this.station.terminal;
                if (!frame) return;
                if (frame.manual) this.request('release');
                else this.station.control('take', '', frame.id + '/' + frame.sequence);
              } })
          }.width('100%')
        }
        if (!this.station.terminal && this.station.terminalOwner) {
          this.hint('此会话有终端记录。重新连接会读取保留的输出，不会重复发送输入。')
          IBestButton({ text: '重新连接', btnWidth: '100%', btnBorderRadius: 10, disabled: this.station.busy,
            onBtnClick: () => { this.station.control('read'); } })
        } else if (!this.station.terminal || this.station.terminal.state === 'exited') {
          IBestButton({ text: '启动终端', btnWidth: '100%', btnBorderRadius: 10, disabled: this.station.busy,
            onBtnClick: () => this.request('open') })
        }
        if (this.station.terminal?.state !== 'exited') {
          this.hint('可用输入 · 选择后核对并发送')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.station.catalog?.terminal?.inputs, (text: string) => {
              Row() {
                IBestButton({ text: text, buttonSize: 'small', btnBorderRadius: 8, plain: true,
                  disabled: this.station.terminal?.state !== 'ready' || this.station.terminal?.more === true,
                  onBtnClick: () => this.request('send', text) })
              }.margin({ right: 8, bottom: 8 })
            })
          }.width('100%')
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
