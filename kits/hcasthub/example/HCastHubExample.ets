// 将本文件复制到宿主 HAP 的 src/main/ets/pages/，按同目录 README 注册页面。
// 示例仅依赖系统 Kit 和 @codelably/hcasthub。每个进程同时只能运行一个接收服务。
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import {
  HCastHubSink, HCastHubSinkOptions, HCastHubSinkListener, HCastHubServiceState,
  HCastHubSessionInfo, HCastHubVideoSize, HCastHubVolume, HCastHubError
} from '@codelably/hcasthub';

// 页面销毁时不能阻塞 UI。让下一页启动前等到上一页的原生资源释放完毕。
let pendingRelease: Promise<void> = Promise.resolve();

@Entry
@ComponentV2
struct HCastHubExample {
  private controller: XComponentController = new XComponentController();
  private sink?: HCastHubSink;
  private boundName: string = '';
  private revision: number = 0;

  @Local surfaceId: string = '';
  @Local receiverName: string = '客厅大屏';
  @Local service: HCastHubServiceState = 'stopped';
  @Local busy: boolean = false;
  @Local disconnecting: boolean = false;
  @Local sessionId: string = '';
  @Local sessionText: string = '暂无会话';
  @Local playing: boolean = false;
  @Local video: string = '—';
  @Local volume: string = '—';
  @Local errorText: string = '';
  @Local ratio: number = 16 / 9;
  @Local stageWidth: number = 1;
  @Local stageHeight: number = 1;

  private resetSession(): void {
    this.sessionId = '';
    this.disconnecting = false;
    this.playing = false;
    this.video = '—';
    this.volume = '—';
    this.ratio = 16 / 9;
  }

  // 回调属于创建时的窗口。旧窗口释放过程中到达的事件不能覆盖新页面的状态。
  private listener(revision: number): HCastHubSinkListener {
    return {
      onServiceStateChanged: (state: HCastHubServiceState): void => {
        if (revision !== this.revision) return;
        // 启动成功也可能是 waitingForNetwork，此时只需等网络恢复。
        this.service = state;
      },
      onSessionChanged: (info: HCastHubSessionInfo): void => {
        if (revision !== this.revision) return;
        if (info.state === 'connecting') {
          this.resetSession();
          this.sessionId = info.sessionId;
          this.errorText = '';
        }
        if (info.sessionId !== this.sessionId) return;
        const device = info.deviceName ? ' · ' + info.deviceName : '';
        this.sessionText = '#' + info.sessionId + ' · ' + info.state + device;
        if (info.state === 'disconnected' || info.state === 'failed') {
          // 结束原因及设备名都是可选字段，保留最后一次会话结果便于排查。
          if (info.reason) this.sessionText += ' · ' + info.reason;
          this.resetSession();
        } else {
          // 首帧成功提交后才撤下遮罩，避免露出上一次投屏的最后一帧。
          this.playing = info.state === 'playing';
        }
      },
      onVideoSizeChanged: (id: string, size: HCastHubVideoSize): void => {
        if (revision !== this.revision || id !== this.sessionId || size.width <= 0 || size.height <= 0) return;
        this.video = size.width + ' × ' + size.height;
        this.ratio = size.width / size.height;
      },
      onVolumeChanged: (id: string, value: HCastHubVolume): void => {
        if (revision !== this.revision || id !== this.sessionId) return;
        // 原生层已经应用音量，页面只显示数值，不要再次调节系统音量。
        this.volume = value.decibels.toFixed(1) + ' dB' + (value.muted ? ' · 静音' : '');
      },
      onError: (error: HCastHubError): void => {
        if (revision !== this.revision || (error.sessionId && error.sessionId !== this.sessionId)) return;
        const session = error.sessionId ? ' · 会话 #' + error.sessionId : '';
        this.errorText = error.stage + ' (' + error.code + ')' + session + ' · ' + error.message;
      }
    };
  }

  private async start(revision: number): Promise<void> {
    // 接收端名进入局域网发现记录。中文可能占多个 UTF-8 字节，不能只检查字符串长度。
    const name = this.receiverName.trim();
    if (!name || /[.\x00-\x1F\x7F]/.test(name) || new util.TextEncoder().encodeInto(name).byteLength > 50) {
      throw new Error('名称须为 1–50 个 UTF-8 字节，不能包含英文句点或控制字符');
    }
    await pendingRelease;
    if (revision !== this.revision) return;

    // 同名可复用 stop() 后的实例。名称在构造时传入，改名必须先释放再创建。
    if (this.sink && this.boundName !== name) {
      await this.sink.release();
      if (revision !== this.revision) return;
      this.sink = undefined;
    }
    if (!this.sink) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options: HCastHubSinkOptions = { receiverName: name };
      this.sink = new HCastHubSink(context, options, this.listener(revision));
      this.boundName = name;
    }
    this.receiverName = name;
    this.sessionText = '暂无会话';
    // 只有 stopped 状态允许绑定。保留十进制字符串，避免大整数精度损失。
    this.sink.presetSurface(this.surfaceId);
    await this.sink.start();
  }

  // 防止连续点击。控制命令的失败通过 Promise 返回，运行中的解码错误通过 onError 返回。
  private async control(action: 'start' | 'stop' | 'release'): Promise<void> {
    if (this.busy || !this.surfaceId) return;
    const revision = this.revision;
    this.busy = true;
    this.errorText = '';
    try {
      if (action === 'start') {
        await this.start(revision);
      } else if (this.sink) {
        if (action === 'stop') {
          await this.sink.stop();
        } else {
          await this.sink.release();
          if (revision === this.revision) this.sink = undefined;
        }
      }
    } catch (e) {
      if (revision === this.revision) this.errorText = (e as Error).message;
    } finally {
      if (revision === this.revision) this.busy = false;
    }
  }

  private async disconnect(): Promise<void> {
    if (!this.sink || !this.sessionId || this.disconnecting || this.busy) return;
    // 固定本次操作的 ID，不能让迟到的断开请求或旧会话的错误影响新会话。
    const id = this.sessionId;
    const revision = this.revision;
    this.disconnecting = true;
    try {
      // 等待 disconnected 回调。断开期间仍允许停止或释放整个服务。
      await this.sink.disconnect(id);
    } catch (e) {
      if (revision === this.revision && id === this.sessionId) this.errorText = (e as Error).message;
    } finally {
      if (revision === this.revision && id === this.sessionId) this.disconnecting = false;
    }
  }

  // 页面隐藏和窗口销毁可能先后发生。先取走实例，重复清理不会再发起一次释放。
  private detach(): void {
    ++this.revision;
    const old = this.sink;
    this.sink = undefined;
    if (old) {
      pendingRelease = old.release().catch((e: Error): void => {
        console.error('HCastHub 释放失败：' + e.message);
      });
    }
  }

  private resetView(): void {
    this.resetSession();
    this.busy = false;
    this.service = 'stopped';
    this.sessionText = '暂无会话';
    this.errorText = '';
  }

  onPageShow(): void {
    // 已有 Surface 可能仍被缓存。返回页面后由用户主动重新启动。
    if (!this.sink) this.resetView();
  }

  onPageHide(): void {
    this.detach();
    this.resetView();
  }

  aboutToDisappear(): void {
    this.detach();
  }

  private canStart(): boolean {
    return this.service === 'stopped' || this.service === 'released';
  }

  private hint(): string {
    if (!this.surfaceId) return '正在准备窗口';
    if (this.sessionId) return '正在等待首帧';
    if (this.service === 'waitingForNetwork') return '等待局域网连接';
    if (this.service === 'ready') return '请在屏幕镜像列表中选择「' + this.boundName + '」';
    return this.canStart() ? '点击“启动接收”开始投屏' : '正在切换服务状态';
  }

  @Builder
  preview() {
    Stack({ alignContent: Alignment.Center }) {
      // 同一个 Surface 贯穿会话。横竖屏切换只调整显示区域，不销毁 XComponent。
      XComponent({ id: 'hcasthub-preview', type: XComponentType.SURFACE, controller: this.controller })
        .width(Math.min(this.stageWidth, this.stageHeight * this.ratio))
        .height(Math.min(this.stageHeight, this.stageWidth / this.ratio))
        .onLoad(() => {
          this.surfaceId = this.controller.getXComponentSurfaceId();
        })
        .onDestroy(() => {
          this.detach();
          this.surfaceId = '';
          this.resetView();
        })
      if (!this.playing) {
        Text(this.hint()).width('100%').height('100%').padding(16)
          .backgroundColor('#101D30').fontColor(Color.White).textAlign(TextAlign.Center)
      }
    }
    .width('100%').aspectRatio(16 / 9).backgroundColor(Color.Black).borderRadius(16).clip(true)
    .onAreaChange((_old: Area, area: Area) => {
      this.stageWidth = Math.max(1, Number(area.width));
      this.stageHeight = Math.max(1, Number(area.height));
    })
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text('HCastHub').fontSize(26).fontWeight(FontWeight.Bold)
        this.preview()
        Text('接收端名称').fontWeight(FontWeight.Medium)
        TextInput({ text: this.receiverName, placeholder: '输入局域网显示名称' })
          .enabled(!this.busy && this.canStart())
          .onChange((name: string) => { this.receiverName = name; })
        Row({ space: 12 }) {
          Button('启动接收').layoutWeight(1)
            .enabled(!!this.surfaceId && !this.busy && this.canStart())
            .onClick(() => { this.control('start'); })
          Button(this.disconnecting ? '正在断开' : '断开会话').layoutWeight(1)
            .enabled(!!this.sessionId && !this.disconnecting && !this.busy)
            .onClick(() => { this.disconnect(); })
        }.width('100%')
        Row({ space: 12 }) {
          Button('停止服务').layoutWeight(1).backgroundColor('#40536B')
            .enabled(!this.busy && !this.canStart())
            .onClick(() => { this.control('stop'); })
          Button('释放实例').layoutWeight(1).backgroundColor('#40536B')
            .enabled(!this.busy && !!this.sink)
            .onClick(() => { this.control('release'); })
        }.width('100%')
        Divider()
        Text('服务  ' + this.service)
        Text('会话  ' + this.sessionText)
        Text('画面  ' + this.video + '    音量  ' + this.volume)
        if (this.errorText) {
          Text(this.errorText).fontColor('#CC4433')
        }
      }
      .width('100%').constraintSize({ maxWidth: 720 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%')
  }
}
