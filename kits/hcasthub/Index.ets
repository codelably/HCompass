import { common } from '@kit.AbilityKit';
import nativeSink from 'libcodelably_hcasthub.so';

export type HCastHubServiceState = 'stopped' | 'starting' | 'waitingForNetwork' | 'ready' | 'stopping' | 'released';
export type HCastHubSessionState = 'connecting' | 'playing' | 'disconnected' | 'failed';
export type HCastHubEndReason = 'senderEnded' | 'linkLost' | 'receiverEnded' | 'unknown';
export interface HCastHubSinkOptions { receiverName: string; }
export interface HCastHubSessionInfo {
  sessionId: string;
  state: HCastHubSessionState;
  deviceName?: string;
  reason?: HCastHubEndReason;
}
export interface HCastHubVideoSize { width: number; height: number; }
export interface HCastHubVolume { decibels: number; muted: boolean; }
export interface HCastHubError {
  stage: 'surface' | 'discovery' | 'connection' | 'video' | 'audio';
  code: number;
  message: string;
  sessionId?: string;
}
export interface HCastHubSinkListener {
  onServiceStateChanged?(state: HCastHubServiceState): void;
  onSessionChanged?(info: HCastHubSessionInfo): void;
  onVideoSizeChanged?(sessionId: string, size: HCastHubVideoSize): void;
  onVolumeChanged?(sessionId: string, volume: HCastHubVolume): void;
  onError?(error: HCastHubError): void;
}

/** 单路镜像接收端。生命周期命令按提交顺序执行。 */
export class HCastHubSink {
  private state: HCastHubServiceState = 'stopped';
  private surface: string = '';
  private dir: string;
  private name: string;
  private listener?: HCastHubSinkListener;
  private generation: number = 0;
  private networkAvailable: boolean = false;
  private session: string = '';
  private commands: Promise<void> = Promise.resolve();
  private disconnected?: () => void;

  constructor(context: common.UIAbilityContext, options: HCastHubSinkOptions, listener?: HCastHubSinkListener) {
    this.dir = context.filesDir;
    this.name = options.receiverName.trim();
    this.listener = listener;
  }

  presetSurface(surfaceId: string): void {
    if (this.state !== 'stopped' || !/^[1-9][0-9]*$/.test(surfaceId)) {
      throw new Error('请在接收服务停止时绑定有效的 Surface');
    }
    this.surface = surfaceId;
  }

  private setState(state: HCastHubServiceState): void {
    this.state = state;
    this.listener?.onServiceStateChanged?.(state);
  }

  private enqueue(command: () => Promise<void>): Promise<void> {
    const result = this.commands.then(command);
    this.commands = result.catch((): void => {});
    return result;
  }

  start(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      if (this.state === 'ready' || this.state === 'waitingForNetwork') return;
      if (this.state === 'released' || !this.surface) throw new Error('请先绑定接收窗口');
      this.networkAvailable = false;
      this.setState('starting');
      const generation = ++this.generation;
      try {
        await nativeSink.start(this.surface, this.dir, this.name,
          (event: string, id: string, first: number, second: number): void => {
            if (generation === this.generation) this.receive(event, id, first, second);
          });
      } catch (error) {
        ++this.generation;
        this.setState('stopped');
        throw error as Error;
      }
      this.setState(this.networkAvailable ? 'ready' : 'waitingForNetwork');
    });
  }

  private receive(event: string, id: string, first: number, second: number): void {
    if (event === 'network') {
      this.networkAvailable = first === 1;
      if (this.state === 'ready' || this.state === 'waitingForNetwork') {
        this.setState(this.networkAvailable ? 'ready' : 'waitingForNetwork');
      }
      return;
    }
    if (event === 'connecting') {
      this.session = id;
      this.listener?.onSessionChanged?.({ sessionId: id, state: 'connecting' });
      return;
    }
    if (id !== this.session) return;
    switch (event) {
      case 'playing':
        this.listener?.onSessionChanged?.({ sessionId: id, state: 'playing' });
        break;
      case 'disconnected':
        this.endSession(first === 1 ? 'receiverEnded' : 'unknown');
        break;
      case 'size':
        this.listener?.onVideoSizeChanged?.(id, { width: first, height: second });
        break;
      case 'volume':
        this.listener?.onVolumeChanged?.(id, { decibels: first, muted: first <= -30 });
        break;
      case 'audioError':
      case 'videoError':
        this.listener?.onError?.({ sessionId: id, stage: event === 'audioError' ? 'audio' : 'video',
          code: first, message: '媒体解码失败' });
        break;
    }
  }

  private endSession(reason: HCastHubEndReason): void {
    const id = this.session;
    this.session = '';
    this.disconnected?.();
    this.disconnected = undefined;
    if (id) this.listener?.onSessionChanged?.({ sessionId: id, state: 'disconnected', reason: reason });
  }

  async disconnect(sessionId: string): Promise<void> {
    if ((this.state !== 'ready' && this.state !== 'waitingForNetwork') || this.disconnected || this.session !== sessionId ||
      !nativeSink.disconnect(sessionId)) throw new Error('指定会话已结束或正在断开');
    return new Promise<void>((resolve: () => void): void => { this.disconnected = resolve; });
  }

  private async stopService(): Promise<void> {
    if (this.state === 'stopped' || this.state === 'released') return;
    this.setState('stopping');
    await nativeSink.stop();
    ++this.generation;
    this.endSession('receiverEnded');
    this.setState('stopped');
  }

  stop(): Promise<void> { return this.enqueue((): Promise<void> => this.stopService()); }

  release(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      if (this.state === 'released') return;
      await this.stopService();
      this.surface = '';
      this.setState('released');
      this.listener = undefined;
    });
  }
}
