import { Cancellation, LLM } from '@codelably/harness-llm';
import { ComponentFrame, CropRect } from './Capture';
import { ScreenPoint, locateScreen } from './Computer';
import { display, window } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { captureWindow, computerAvailable } from './Window';

export interface DesktopFrame extends ComponentFrame {
  /** 仅作本机变化检测，不证明窗口归属，不提供给模型。 */
  layout: string;
}

async function desktopLayout(): Promise<string> {
  try {
    const d = display.getDefaultDisplaySync();
    const rects = await window.getAllWindowLayoutInfo(d.id);
    if (!rects.length || rects.length > 256) return '';
    const values: number[] = [d.id, d.width, d.height, d.rotation, d.densityPixels];
    for (const item of rects) {
      const r = item.windowRect;
      if (r.width <= 0 || r.height <= 0) return '';
      values.push(r.left, r.top, r.width, r.height);
    }
    return values.every((n: number) => Number.isFinite(n)) ? JSON.stringify(values) : '';
  } catch (err) { return ''; }
}

/** 只在明确请求整个主屏时调用。布局不可用时仍允许原有的单次预览和问答。 */
export async function captureDesktop(signal: Cancellation): Promise<DesktopFrame> {
  if (!computerAvailable() || signal.isCancelled()) throw new Error('Unavailable');
  // 工作台提交后会卸载文本框，等输入法和候选窗开始退场再记录布局基线。
  await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 250); });
  if (signal.isCancelled()) throw new Error('Cancelled');
  const before = await desktopLayout();
  const frame = await captureWindow(signal, 'display');
  const after = await desktopLayout();
  if (signal.isCancelled()) throw new Error('Cancelled');
  return { data: frame.data, region: frame.region, layout: before === after ? before : '' };
}

function patchBounds(frame: ComponentFrame, point: ScreenPoint): CropRect {
  const w = frame.region.width;
  const h = frame.region.height;
  if (!Number.isSafeInteger(w) || !Number.isSafeInteger(h) || w < 96 || h < 64 || w * h > 8388608 ||
    !Number.isInteger(point.x) || !Number.isInteger(point.y) || point.x < 0 || point.x > 1000 ||
    point.y < 0 || point.y > 1000) throw new Error('Invalid reference');
  const x = Math.min(w - 96, Math.max(0, Math.round(point.x * (w - 1) / 1000) - 48));
  const y = Math.min(h - 64, Math.max(0, Math.round(point.y * (h - 1) / 1000) - 32));
  return { x, y, width: 96, height: 64 };
}

async function readPatch(frame: ComponentFrame, rect: CropRect): Promise<Uint8Array> {
  const prefix = 'data:image/jpeg;base64,';
  if (!frame.data.startsWith(prefix + '/9j/') || frame.data.length > 1398127) throw new Error('Invalid JPEG');
  const data = new util.Base64Helper().decodeSync(frame.data.substring(prefix.length));
  const source = image.createImageSource(data.buffer);
  try {
    const info = await source.getImageInfo();
    if (info.size.width !== frame.region.width || info.size.height !== frame.region.height) throw new Error('Size changed');
    const map = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      desiredRegion: { x: rect.x, y: rect.y, size: { width: rect.width, height: rect.height } } });
    try {
      const size = (await map.getImageInfo()).size;
      if (size.width !== rect.width || size.height !== rect.height) throw new Error('Unexpected crop');
      const pixels = new ArrayBuffer(rect.width * rect.height * 4);
      await map.readPixelsToBuffer(pixels);
      return new Uint8Array(pixels);
    } finally { await map.release(); }
  } finally { await source.release(); }
}

// 局部平坦区域无法作参照。允许少量编码噪声，按小块检查变化，避免小图标淹没在大面积背景里。
function samePatch(first: Uint8Array, second: Uint8Array): boolean {
  if (first.length !== 96 * 64 * 4 || second.length !== first.length) return false;
  let min = 255;
  let max = 0;
  let ink = 0;
  for (let y = 0; y < 64; y += 8) {
    for (let x = 0; x < 96; x += 8) {
      let changed = 0;
      for (let row = y; row < y + 8; row++) {
        for (let col = x; col < x + 8; col++) {
          const i = 4 * (row * 96 + col);
          const value = (first[i] + first[i + 1] + first[i + 2]) / 3;
          min = Math.min(min, value);
          max = Math.max(max, value);
          if (col > 0 && Math.abs(first[i] - first[i - 4]) > 24) ink++;
          const diff = Math.max(Math.abs(first[i] - second[i]), Math.abs(first[i + 1] - second[i + 1]),
            Math.abs(first[i + 2] - second[i + 2]));
          if (diff > 48 || (diff > 12 && ++changed > 3)) return false;
        }
      }
    }
  }
  return max - min >= 32 && ink >= 8;
}

/** 只读建议。先确认外发一次，再由用户主动授权一次本地复核。没有任何系统输入接口。 */
export class DesktopGuide {
  private readonly frame: DesktopFrame;
  private readonly signal: Cancellation;
  private point?: ScreenPoint;
  private started: boolean = false;
  private deadline: number = 0;

  constructor(frame: DesktopFrame, signal: Cancellation) {
    const r = frame.region;
    if (!frame.layout || r.x !== 0 || r.y !== 0) throw new Error('No stable display');
    this.frame = { layout: frame.layout, data: frame.data, region: { x: 0, y: 0, width: r.width, height: r.height } };
    this.signal = signal;
  }

  async suggest(client: LLM, goal: string): Promise<string> {
    if (this.started || this.signal.isCancelled()) throw new Error('Unavailable');
    this.started = true;
    this.deadline = Date.now() + 30000;
    const point = await locateScreen(client, this.frame.data, goal, this.signal);
    if (!this.valid()) throw new Error('Expired');
    patchBounds(this.frame, point);
    this.point = point;
    return point.label;
  }

  private valid(): boolean {
    const now = Date.now();
    return !this.signal.isCancelled() && now >= this.deadline - 30000 && now < this.deadline;
  }

  async check(read: (signal: Cancellation) => Promise<DesktopFrame>): Promise<ScreenPoint | undefined> {
    const point = this.point;
    this.point = undefined;
    if (!point || !this.valid()) return undefined;
    const next = await read(this.signal);
    if (!this.valid() || !next.layout || next.layout !== this.frame.layout ||
      next.region.x !== 0 || next.region.y !== 0 || next.region.width !== this.frame.region.width ||
      next.region.height !== this.frame.region.height) return undefined;
    const rect = patchBounds(this.frame, point);
    const first = await readPatch(this.frame, rect);
    if (!this.valid()) return undefined;
    const second = await readPatch(next, rect);
    return this.valid() && samePatch(first, second) ? point : undefined;
  }
}
