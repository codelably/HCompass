import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { AgentAccess } from './AgentAccess';
import { NotesChannel } from './NotesChannel';

@ComponentV2
export struct AgentPanel {
  @Param activePage: boolean = true;
  @Event exitPanel: () => void = () => {};
  @Local private message: string = '';
  @Local private code: string = '';
  @Local private busy: boolean = false;
  private expiry: number = -1;
  private alive: boolean = true;

  @Monitor('activePage')
  hide(): void {
    if (!this.activePage) this.code = '';
  }

  aboutToDisappear(): void {
    this.alive = false;
    clearTimeout(this.expiry);
    this.code = '';
  }

  private async update(action: string): Promise<void> {
    if (!this.alive || !this.activePage || this.busy) return;
    this.busy = true;
    this.code = '';
    clearTimeout(this.expiry);
    let access: AgentAccess | undefined = undefined;
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) throw new Error('Missing context');
      access = await AgentAccess.open(context);
      if (!this.alive || !this.activePage) return;
      if (action === 'issue') {
        this.code = access.issue();
        this.message = '只交给可信测试客户端，60 秒内仅可使用一次。';
        this.expiry = setTimeout(() => { this.code = ''; this.message = '配对码已失效。'; }, 60000);
      } else if (action === 'revoke') {
        access.revoke();
        this.message = '已撤销配对码和当前连接的授权。';
      } else {
        this.message = await this.check(access);
      }
    } catch (err) { this.message = '操作失败，请检查运行环境。'; }
    finally { await access?.close(); this.busy = false; }
  }

  private async check(access: AgentAccess): Promise<string> {
    const token = access.issue();
    const grant = access.claim(token);
    const channel = new NotesChannel(() => access.valid(grant));
    try {
      if (!grant || access.claim(token)) throw new Error('Pairing failed');
      const start = '{"jsonrpc":"2.0","id":"1","method":"message/send","params":{"message":' +
        '{"kind":"message","role":"user","messageId":"check","metadata":{"skillId":"notes.outline"},' +
        '"parts":[{"kind":"text","text":"评审；评审；发布"}]}}}';
      const get = '{"jsonrpc":"2.0","id":"2","method":"tasks/get","params":{"id":"task-check"}}';
      if (!channel.receive(start).includes('"working"')) throw new Error('Start failed');
      await new Promise<void>((resolve) => { setTimeout(resolve, 100); });
      const result = channel.receive(get);
      if (!result.includes('"completed"') || !result.includes('• 评审') || !result.includes('• 发布')) {
        throw new Error('Task failed');
      }
      access.revoke();
      if (!channel.receive(get).includes('Authorization required')) throw new Error('Revocation failed');
      return '自检通过 · 配对、重复拒绝、笔记整理、查询和撤权';
    } finally {
      channel.close();
      access.revoke();
    }
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Text('系统智能体').fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary'))
        Text('笔记整理  ·  notes.outline').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary'))
        Text('仅按标点拆分和去重，在本机处理。连接不能访问会话、待办或在线模型。')
          .fontSize(15).lineHeight(23).fontColor($r('sys.color.font_secondary'))
        Text('开发配对仅供本机测试。生成新码或自检会撤销旧授权。配对后 3 分钟有效，最多 16 项任务。')
          .fontSize(14).lineHeight(22).fontColor($r('sys.color.font_secondary'))
        if (this.code) {
          Text(this.code).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary'))
        }
        if (this.message) { Text(this.message).fontSize(15).fontColor($r('sys.color.font_primary')) }
        IBestButton({ text: '生成一次性配对码', btnBorderRadius: 8, color: '#416BEB', btnWidth: '100%', disabled: this.busy,
          onBtnClick: () => { this.update('issue'); } })
        IBestButton({ text: '撤销授权', plain: true, btnBorderRadius: 8, color: '#B94E38', btnWidth: '100%', disabled: this.busy,
          onBtnClick: () => { this.update('revoke'); } })
        IBestButton({ text: '运行本地自检', plain: true, btnBorderRadius: 8, color: '#416BEB', btnWidth: '100%', disabled: this.busy,
          onBtnClick: () => { this.update('check'); } })
        Text('自检在应用内调用任务处理器，不经过系统跨应用通信。').fontSize(13).fontColor($r('sys.color.font_secondary'))
        IBestButton({ text: '返回工作台', color: '#416BEB', btnBorderRadius: 8, btnWidth: '100%', disabled: this.busy,
          onBtnClick: () => this.exitPanel() })
      }.alignItems(HorizontalAlign.Start).padding(24).width('100%').constraintSize({ maxWidth: 580 })
    }.height('100%').width('100%')
  }
}
