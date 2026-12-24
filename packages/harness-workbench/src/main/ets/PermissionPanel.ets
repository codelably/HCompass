import { PermissionPreset } from '@codelably/harness';
import { IBestButton, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { Workspace } from './Workspace';

@ComponentV2
export struct PermissionPanel {
  @Require @Param desk: Workspace;
  @Local private pending: string = '';
  @Local private warning: string = '';

  @Monitor('desk.chat.session', 'desk.permission')
  reset(): void { this.pending = ''; this.warning = ''; }

  private choose(mode: PermissionPreset): void {
    this.reset();
    if (mode === this.desk.permission) return;
    if (mode === 'sessionRead') this.pending = this.desk.chat.session;
    else this.apply(mode, this.desk.chat.session);
  }

  private apply(mode: PermissionPreset, scope: string): void {
    if (!this.desk.setPermission(mode, scope)) {
      this.warning = this.desk.turnBudget ? '请先在本轮上下文中恢复默认预算。' : '当前无法切换，请先处理会话中的操作。';
      return;
    }
    this.reset();
  }

  private async enable(): Promise<void> {
    try { await this.desk.enableFiles(true); }
    catch (err) { this.warning = '文件工具未开启，请在文件与记忆中检查。'; }
  }

  @Builder
  option(mode: PermissionPreset, label: string, note: string, icon: string) {
    Row({ space: 12 }) {
      IBestIcon({ name: icon, iconSize: 19, color: this.desk.permission === mode ?
        $r('app.color.wb_accent') : $r('app.color.wb_muted') })
      Column({ space: 3 }) {
        Text(label).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Text(note).fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      IBestIcon({ name: this.desk.permission === mode ? 'checked' : 'circle', iconSize: 19,
        color: this.desk.permission === mode ? $r('app.color.wb_accent') : $r('app.color.wb_muted') })
    }.width('100%').padding(12).borderRadius(10).hoverEffect(HoverEffect.Auto).focusable(true)
      .backgroundColor(this.desk.permission === mode ? $r('app.color.wb_tint') : $r('app.color.wb_bg'))
      .accessibilityGroup(true).accessibilitySelected(this.desk.permission === mode)
      .enabled(this.desk.ready && !this.desk.chat.running).onClick(() => this.choose(mode))
  }

  @Builder
  review() {
    Column({ space: 10 }) {
      Text('允许当前模型读取会话副本？').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      Text('模型可反复列出、读取和检索本会话现有及后续加入的文件。' +
        (this.desk.destination ? '结果将发送给 ' + this.desk.chat.model + '（' + this.desk.destination + '）。' : '本地演示不会联网。') +
        '写入和命令仍需确认。切换会话、模型或转入后台会撤销授权。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_text'))
      if (!this.desk.filesEnabled) {
        Text('尚未开启文件工具。开启后仍需单独确认读取授权。')
          .fontSize(13).lineHeight(19).fontColor($r('app.color.wb_muted'))
      }
      Row({ space: 8 }) {
        IBestButton({ text: '取消', btnWidth: '100%', btnBorderRadius: 8, plain: true,
          color: $r('app.color.wb_accent'), onBtnClick: () => this.reset() }).layoutWeight(1)
        IBestButton({ text: this.desk.filesEnabled ? '允许本会话' : '开启文件工具',
          disabled: !this.desk.ready || !this.desk.toolsSupported, btnWidth: '100%', btnBorderRadius: 8,
          color: $r('app.color.wb_action'), onBtnClick: () => {
            if (!this.desk.filesEnabled) this.enable();
            else this.apply('sessionRead', this.pending);
          } }).layoutWeight(2)
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
  }

  build() {
    Column({ space: 6 }) {
      Text('会话权限').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
      Text('仅限制当前对话中的模型工具。不会改变手动操作或已批准的独立任务。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')).margin({ bottom: 4 })
      this.option('readOnly', '只读', '仅提供副本查询工具，读取前仍需确认。', 'eye-o')
      this.option('ask', '逐次确认', '按工具开关提供能力，文件操作逐次审批。', 'shield-o')
      this.option('sessionRead', '会话读取授权', '允许当前模型多次读取副本，写入仍需确认。', 'description')
      if (this.pending) { this.review() }
      if (this.desk.permission === 'sessionRead') {
        Text('已授权 · 列出文件、读取文件、搜索文件').fontSize(13).fontColor($r('app.color.wb_accent'))
        IBestButton({ text: '撤销读取授权', plain: true, btnBorderRadius: 8, btnWidth: '100%',
          color: $r('app.color.wb_accent'), onBtnClick: () => this.desk.revokeReads() })
      }
      if (this.warning) { Text(this.warning).fontSize(13).fontColor($r('app.color.wb_danger')) }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}
