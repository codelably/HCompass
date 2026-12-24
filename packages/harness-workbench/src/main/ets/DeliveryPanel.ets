import { common } from '@kit.AbilityKit';
import { IBestButton } from '@ibestservices/ibest-ui-v2';
import { ProjectStation } from './ProjectStation';
import { StationDelivery } from './SessionTools';
import { PatchDiff } from './ProjectPanel';
import { exportDocument } from './ProjectPicker';

@ComponentV2
export struct DeliveryPanel {
  @Require @Param station: ProjectStation;
  @Require @Param item: StationDelivery;
  @Event closeReview: () => void = () => {};
  @Local private exporting: boolean = false;
  @Local private note: string = '';

  private async save(): Promise<void> {
    if (this.exporting || this.station.busy) return;
    this.exporting = true;
    try {
      const body = this.station.exportDelivery(this.item);
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.note = await exportDocument(context, this.item.id + '.json', body) ? '已导出变更集。' : '已取消导出。';
    } catch (error) { this.note = '未能导出，请核对会话副本或保存位置。'; }
    finally { this.exporting = false; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
      .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('交付审阅 · ' + this.item.change.files.length + ' 个文件').layoutWeight(1)
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        IBestButton({ text: '返回', plain: true, buttonSize: 'small', btnBorderRadius: 8,
          disabled: this.station.busy || this.exporting, onBtnClick: () => this.closeReview() })
      }.width('100%')
      this.hint('变更集 ' + this.item.id)
      if (this.item.head) { this.hint('Git ' + this.item.head) }
      if (this.station.catalog?.verification) {
        this.hint('验证方案 · ' + this.station.catalog.verification.title + ' · ' +
          this.station.catalog.verification.id.slice(0, 12) + '\n' +
          (this.station.catalog.verification.runner === 'device' ? 'Hypium 模拟器测试' :
            this.station.catalog.verification.runner === 'local' ? 'Hvigor 本地测试' : '测试') +
          (this.station.catalog.verification.install ? ' → 安装依赖' : '') +
          (this.station.catalog.verification.kind ? ' → 构建 ' +
            this.station.catalog.verification.kind.toUpperCase() : ' · 未配置构建，不能写回'))
      }
      PatchDiff({ edits: this.item.change.files })
      if (this.station.deliveryBlock(this.item)) {
        this.hint(this.station.deliveryBlock(this.item))
      } else {
        this.hint('暂存会发送以上路径、变更片段和版本摘要。验证和写回均需在开发机另行批准。')
      }
      Row({ space: 8 }) {
        IBestButton({ text: '导出 JSON', plain: true, buttonSize: 'small', btnBorderRadius: 8,
          disabled: this.station.busy || this.exporting, onBtnClick: () => { this.save(); } })
        Blank()
        if (!this.station.deliveryBlock(this.item)) {
          IBestButton({ text: '查询回执', plain: true, buttonSize: 'small', btnBorderRadius: 8,
            disabled: this.station.busy || this.exporting, onBtnClick: () => { this.station.deliver(this.item, false); } })
          IBestButton({ text: '确认暂存', buttonSize: 'small', btnBorderRadius: 8, color: $r('app.color.wb_action'),
            disabled: this.station.busy || this.exporting, onBtnClick: () => { this.station.deliver(this.item, true); } })
        }
      }.width('100%')
      if (this.note) { this.hint(this.note) }
      if (this.station.deliveryStatus) {
        Column() { this.hint(this.station.deliveryStatus) }
          .padding(12).borderRadius(12).backgroundColor($r('app.color.wb_soft')).width('100%').alignItems(HorizontalAlign.Start)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
