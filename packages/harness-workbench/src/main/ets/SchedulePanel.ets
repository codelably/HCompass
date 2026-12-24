import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessIconButton } from '@codelably/harness-ui';
import { ScheduledTask } from './Schedule';
import { Workspace } from './Workspace';

export async function dismissReminder(id: number): Promise<void> {
  try { await reminderAgentManager.cancelReminder(id); } catch (err) {}
}

function dueText(stamp: number): string {
  const d = new Date(stamp);
  return (d.getMonth() + 1) + ' 月 ' + d.getDate() + ' 日 ' + d.getHours().toString().padStart(2, '0') + ':' +
    d.getMinutes().toString().padStart(2, '0') + ':' + d.getSeconds().toString().padStart(2, '0');
}

function statusLabel(task: ScheduledTask, route: string): string {
  if (task.status === 'queued' && task.route && route !== task.route) return '等待原模型';
  const labels: Record<string, string> = {
    'queued': '已排队', 'running': '执行中', 'completed': '已完成', 'failed': '失败', 'interrupted': '已中断',
    'missed': '待确认', 'expired': '已过期', 'cancelled': '已取消'
  };
  return labels[task.status] ?? '请核对';
}

@ComponentV2
export struct SchedulePanel {
  @Require @Param desk: Workspace;
  @Event close: () => void = () => {};
  @Local private delay: number = 60;
  @Local private repeat: boolean = false;
  @Local private remind: boolean = false;
  @Local private online: boolean = false;
  @Local private prompt: string = '';
  @Local private approval: string = '';
  @Local private retry: string = '';
  @Local private note: string = '';
  @Local private busy: boolean = false;

  aboutToAppear(): void {
    try { this.desk.refreshQueue(); } catch (err) { this.note = '未能读取队列。'; }
  }

  private async plan(): Promise<void> {
    if (this.busy) return;
    const prompt = this.online ? this.prompt.trim() : '';
    if (this.online && (!prompt || !this.desk.destination)) return;
    if (prompt && this.approval !== this.desk.scheduleRoute) {
      this.approval = this.desk.scheduleRoute;
      return;
    }
    this.busy = true;
    try {
      const task = this.desk.enqueue(this.delay, prompt, this.approval, this.repeat);
      this.approval = '';
      this.prompt = '';
      this.note = '已加入队列，到期时间 ' + dueText(task.due);
      if (this.remind) {
        try {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
          if (!await notificationManager.isNotificationEnabled()) await notificationManager.requestEnableNotification(context);
          const seconds = Math.ceil((task.due - Date.now()) / 1000);
          if (seconds <= 0) throw new Error('Expired');
          const request: reminderAgentManager.ReminderRequestTimer = {
            reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER, triggerTimeInSeconds: seconds,
            title: 'Harness 任务到期', content: '打开工作台查看任务队列', ringDuration: 0,
            tapDismissed: true, notificationId: Math.floor(Math.random() * 1000000000),
            wantAgent: { pkgName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }
          };
          const id = await reminderAgentManager.publishReminder(request);
          try {
            if (!this.desk.bindReminder(task, id)) throw new Error('Cancelled');
          } catch (err) { await dismissReminder(id); throw new Error('Cancelled'); }
          this.note = '已加入队列，系统提醒已设置。';
        } catch (err) {
          const code = (err as BusinessError).code;
          this.note = code === 1700002 ? '系统提醒额度不足（1700002）。任务已保存，到期后请返回工作台。' :
            '任务已创建，系统提醒未设置' + (code ? '（' + code + '）' : '') + '。请在到期后返回工作台。';
        }
      }
    } catch (err) { this.note = '创建失败，请检查模型状态或清理已结束的任务。'; }
    finally { this.busy = false; }
  }

  @Builder
  small(label: string, click: () => void) {
    IBestButton({ text: label, buttonSize: 'small', plain: true, btnBorderRadius: 8, color: $r('app.color.wb_action'),
      disabled: this.busy, onBtnClick: click })
  }

  @Builder
  chip(seconds: number, label: string) {
    Text(label).fontSize(14).fontColor(this.delay === seconds ? $r('app.color.wb_accent') : $r('app.color.wb_text'))
      .padding({ top: 10, bottom: 10 }).layoutWeight(1).textAlign(TextAlign.Center).borderRadius(9)
      .backgroundColor(this.delay === seconds ? $r('app.color.wb_tint') : $r('app.color.wb_soft'))
      .onClick(() => { if (!this.busy) { this.delay = seconds; this.approval = ''; } })
  }

  @Builder
  item(task: ScheduledTask) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(task.model).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_text'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(statusLabel(task, this.desk.scheduleRoute)).fontColor($r('app.color.wb_accent')).fontSize(14)
      }.width('100%')
      Text(task.title + ' · ' + dueText(task.due) + (task.reminder >= 0 ? ' · 已设提醒' : ''))
        .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
      Text(task.prompt || '检查会话文件中的待处理标记').fontSize(14).lineHeight(21).fontColor($r('app.color.wb_text'))
      if (task.interval) {
        Text('每 ' + task.interval / 1000 + ' 秒一次' + (task.lastDecision ? ' · ' + task.lastDecision : ''))
          .fontSize(13).fontColor($r('app.color.wb_muted'))
      }
      if (task.result) {
        Text(task.result).width('100%').padding(10).borderRadius(10).backgroundColor($r('app.color.wb_tint'))
          .fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      }
      if (task.attempts > 0) {
        Text('尝试 ' + task.attempts + ' 次' + (task.tokens ? ' · 上报 ' + task.tokens + ' Token' : ''))
          .fontSize(13).fontColor($r('app.color.wb_muted'))
      }
      if (task.status === 'missed') {
        Text('累计 ' + task.missed + ' 个触发点，只执行一次。' + (task.route ?
          task.route === this.desk.scheduleRoute ? '确认后向原模型发送上方内容，可能计费。' : '请先切回原模型。' : '只检查本机会话副本。'))
          .fontSize(14).lineHeight(20).fontColor($r('app.color.wb_text'))
        Flex({ wrap: FlexWrap.Wrap }) {
          if (!task.route || task.route === this.desk.scheduleRoute) {
            this.small(task.route ? '确认发送一次' : '补跑一次', () => { this.desk.runDue(Date.now(), task); })
          }
          this.small('跳过本次', () => this.desk.updateTask(task, 'skip'))
          this.small('取消任务', () => this.desk.updateTask(task, 'cancel'))
        }
      } else if (this.retry === task.id) {
        Text(task.route ? '将重新请求原模型，之前的请求可能已计费。' : '将重新检查当前副本。')
          .fontSize(14).fontColor($r('app.color.wb_text'))
        Row({ space: 8 }) {
          this.small('返回', () => { this.retry = ''; })
          this.small('确认重试', () => { this.retry = ''; this.desk.updateTask(task, 'retry'); })
        }
      } else {
        Row({ space: 8 }) {
          if (task.status === 'queued' || task.status === 'running') {
            this.small('取消任务', () => this.desk.updateTask(task, 'cancel'))
          } else {
            if (['failed', 'interrupted', 'expired'].includes(task.status) &&
              (!task.route || task.route === this.desk.scheduleRoute)) {
              this.small('重试', () => { this.retry = task.id; })
            }
            this.small('移除记录', () => this.desk.updateTask(task, 'delete'))
          }
        }
      }
    }.width('100%').padding(15).borderRadius(15).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.wb_soft'))
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回会话', action: () => { if (!this.busy) this.close(); } })
        Text('任务队列').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
        Text('本工作区 · ' + this.desk.queue.length + ' / 30').fontSize(13).fontColor($r('app.color.wb_muted'))
      }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Text(this.online ? this.repeat ? '周期模型分析' : '单次模型分析' : '会话文件检查').fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.wb_text')).layoutWeight(1)
            if (this.desk.destination) {
              this.small(this.online ? '改为本机检查' : '改用在线模型', () => {
                this.online = !this.online; this.approval = '';
              })
            }
          }.width('100%')
          if (this.online) {
            TextArea({ text: this.prompt, placeholder: '只发送在这里填写的分析任务' }).height(98).maxLength(2000)
              .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
              .onChange((text: string) => { this.prompt = text; this.approval = ''; })
          }
          Text(this.online ? (this.repeat ? '每次确认后向 ' : '到期时向 ') + this.desk.chat.model + '（' + this.desk.destination + '）发送一次请求，可能计费。无历史、附件和工具。' :
            '到期检查本会话副本中的待办、JSON 格式和合并冲突标记。仅在本机处理。')
            .fontSize(14).lineHeight(22).fontColor($r('app.color.wb_muted'))
          Row({ space: 6 }) {
            this.chip(10, '10 秒')
            this.chip(60, '1 分钟')
            this.chip(900, '15 分钟')
            this.chip(3600, '1 小时')
            this.chip(86400, '1 天')
          }.width('100%')
          Row() {
            Text('按此间隔重复').fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
            IBestSwitch({ value: this.repeat, switchSize: 21, activeColor: $r('app.color.wb_action'),
              disabled: this.busy, onChange: () => { this.repeat = !this.repeat; this.approval = ''; this.remind = false; } })
          }.width('100%')
          if (!this.repeat && canIUse('SystemCapability.Notification.ReminderAgent')) {
            Row() {
              Text('到期时系统提醒').fontSize(15).fontColor($r('app.color.wb_text')).layoutWeight(1)
              IBestSwitch({ value: this.remind, switchSize: 21, activeColor: $r('app.color.wb_action'),
                disabled: this.busy, onChange: () => { this.remind = !this.remind; this.approval = ''; } })
            }.width('100%')
          }
          Text(this.repeat ? '仅在前台调度。错过的次数合并处理，在线任务每次发送前都需确认。' :
            '在工作台前台执行。退到后台后请返回查看，在线任务逾期超过 10 分钟需重新确认。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
          IBestButton({ text: this.approval ? this.repeat ? '确认创建周期任务' : '确认预约并允许发送' : this.online ? '核对预约' : '加入队列',
            btnWidth: '100%', color: $r('app.color.wb_action'), btnBorderRadius: 8,
            disabled: this.busy || (this.online && !this.prompt.trim()) || !this.desk.ready,
            onBtnClick: () => this.plan() })
          if (this.note || this.desk.queueNotice) {
            Text(this.desk.queueNotice || this.note).fontSize(14).lineHeight(20).fontColor($r('app.color.wb_accent'))
          }
          Divider()
          ForEach(this.desk.queue, (task: ScheduledTask) => { this.item(task) },
            (task: ScheduledTask) => task.id + task.revision)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 26 })
      }.layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').constraintSize({ maxWidth: 720 }).padding(16)
  }
}
