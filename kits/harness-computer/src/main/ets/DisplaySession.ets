import { window } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { RequestSignal } from '@codelably/harness-llm';
import { encodeFrame } from './Capture';
import { computerAvailable } from './Window';
import nativeWindow from 'libhcwindow.so';

/** 每次共享只打开一个系统采集源。相邻请求间只检查授权，不缓存图像。 */
export class DisplaySession {
  private id: number = 0;
  private timer: number = -1;
  private off?: () => void;
  private signal: RequestSignal;
  private surface: string = '';
  private closed: boolean = false;
  private reading: boolean = false;
  recover?: () => Promise<string>;
  hostRect?: window.Rect;
  windowsAuthorized: boolean = false;
  private windowsOnly: boolean = false;

  get partial(): boolean { return this.windowsOnly; }

  constructor(signal: RequestSignal) {
    this.signal = signal;
  }

  get active(): boolean { return !this.closed && !!this.id && !!this.surface; }

  check(): void {
    if (this.closed || this.signal.isCancelled() || !computerAvailable()) throw new Error('Display unavailable');
    if (!this.id) return;
    const sample = nativeWindow.read(this.id);
    if (sample.code || (this.surface && sample.surface !== this.surface)) {
      this.signal.cancel();
      throw new Error('Capture revoked');
    }
    if (sample.surface) this.surface = sample.surface;
  }

  private start(): void {
    if (this.id) return;
    const id = nativeWindow.start(true);
    if (id <= 0) throw new Error('Capture unavailable');
    this.id = id;
    this.off = this.signal.onCancel(() => this.close());
    this.timer = setInterval(() => {
      if (this.closed) return;
      try { this.check(); } catch (error) { this.signal.cancel(); }
    }, 120);
  }

  /** Wait for the OS to confirm the selected main display without acquiring a PixelMap. */
  async authorize(): Promise<void> {
    this.check();
    if (this.active) return;
    if (this.reading) throw new Error('Capture busy');
    this.reading = true;
    try {
      this.start();
      for (let attempt = 0; attempt < 375; attempt++) {
        this.check();
        if (this.active) return;
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 80); });
      }
      throw new Error('Capture timeout');
    } finally {
      this.reading = false;
    }
  }

  async next(): Promise<string> {
    this.check();
    if (this.reading) throw new Error('Capture busy');
    this.reading = true;
    try {
      const until = Date.now() + (this.id ? 6500 : 30000);
      this.start();
      let ready = 0;
      while (Date.now() < until) {
        this.check();
        const surface = this.surface;
        // 等待系统授权框退场，后续仍只读最初授权的 Surface。
        if (surface && ++ready >= 4) {
          if (this.recover && ready >= (this.windowsOnly ? 5 : 14)) {
            this.check();
            this.windowsOnly = true;
            const data = await this.recover();
            this.check();
            return data;
          }
          let map: image.PixelMap | undefined;
          try { map = await image.createPixelMapFromSurface(surface); } catch (err) { map = undefined; }
          if (!map) {
            await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
            continue;
          }
          const frame = await encodeFrame(map);
          this.check();
          this.windowsOnly = false;
          return frame.data;
        }
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 80); });
      }
      throw new Error('No fresh frame');
    } finally {
      this.reading = false;
    }
  }

  /** 从本轮已授权主屏的同一帧取局部。不会重新截屏，解码或裁剪失败时不回退到整图。 */
  async detail(frame: string, region: string): Promise<string> {
    this.check();
    if (!this.id || !this.surface || this.reading || !/^(左侧|右侧|上方|下方|左上|右上|左下|右下|中央)$/.test(region)) {
      throw new Error('Invalid detail');
    }
    const bytes = new util.Base64Helper().decodeSync(frame.slice('data:image/jpeg;base64,'.length));
    const src = image.createImageSource(bytes.buffer);
    try {
      const size = (await src.getImageInfo()).size;
      this.check();
      const width = /^(上方|下方)$/.test(region) ? size.width : Math.ceil(size.width / 2);
      const height = /^(左侧|右侧)$/.test(region) ? size.height : Math.ceil(size.height / 2);
      const x = region === '中央' ? Math.floor(size.width / 4) : region.startsWith('右') ? size.width - width : 0;
      const y = region === '中央' ? Math.floor(size.height / 4) : region.includes('下') ? size.height - height : 0;
      const map = await src.createPixelMap({ desiredRegion: { x, y, size: { width, height } } });
      const part = await encodeFrame(map);
      this.check();
      if (part.region.width !== width || part.region.height !== height) throw new Error('Unexpected crop');
      return part.data;
    } finally { await src.release(); }
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.recover = undefined;
    if (this.timer !== -1) clearInterval(this.timer);
    this.off?.();
    if (this.id) nativeWindow.stop(this.id);
    this.id = 0;
    this.surface = '';
  }
}
