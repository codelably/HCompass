import { IBestIcon } from '@ibestservices/ibest-ui-v2';
import { ExecutionPolicy } from './ProjectStation';

@ComponentV2
export struct StationPolicyView {
  @Require @Param policy: ExecutionPolicy;

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        IBestIcon({ name: 'lock', iconSize: 16, color: $r('app.color.wb_accent') })
        Text(this.policy.mode === 'read-only' ? '只读副本' : '临时可写副本')
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
        Blank()
        Text(this.policy.memoryMiB + ' MiB · CPU ' + this.policy.cpuSeconds + ' 秒')
          .fontSize(12).fontColor($r('app.color.wb_muted'))
      }.width('100%')
      Text((this.policy.mode === 'read-only' ? '仅读取授权文件和入口脚本，禁止写入。' : '写入仅限本次副本，退出后清理。') +
        '进程树随任务回收，禁止脚本启动子进程。网络未隔离。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
    }.padding(12).width('100%').alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.wb_tint')).borderRadius(10)
  }
}
