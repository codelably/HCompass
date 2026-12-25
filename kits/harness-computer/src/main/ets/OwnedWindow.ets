import { UIContext, window, display } from '@kit.ArkUI';
import { Cancellation } from '@codelably/harness-llm';
import { ComponentFrame, encodeFrame } from './Capture';
import { computerAvailable } from './Window';

/** Bind the owning ArkUI window. Never accept a window ID from a model or enumerate other apps. */
export class WindowBinding {
  readonly host: window.Window;
  readonly id: number;
  readonly rect: window.Rect;
  private readonly signature: string;
  private readonly lost: () => void;
  private closed: boolean = false;
  private permissionFocus: boolean = false;
  private readonly invalidate = (): void => {
    if (this.closed) return;
    this.close();
    this.lost();
  };
  private readonly lifecycle = (event: window.WindowEventType): void => {
    if (this.permissionFocus && event === window.WindowEventType.WINDOW_INACTIVE) {
      this.permissionFocus = false;
      return;
    }
    if (event !== window.WindowEventType.WINDOW_ACTIVE && event !== window.WindowEventType.WINDOW_SHOWN) this.invalidate();
  };

  private readonly externalNavigation: boolean;

  constructor(context: UIContext, lost: () => void, externalNavigation: boolean = false) {
    this.externalNavigation = externalNavigation;
    const name = context.getWindowName();
    if (!computerAvailable() || !name) throw new Error('Unavailable window');
    this.host = window.findWindow(name);
    const properties = this.host.getWindowProperties();
    this.id = properties.id;
    this.rect = properties.windowRect;
    this.lost = lost;
    this.signature = this.read();
    if (!this.signature) throw new Error('Inactive window');
    try {
      this.host.on('windowEvent', this.lifecycle);
      this.host.on('windowRectChange', this.invalidate);
      this.host.on('displayIdChange', this.invalidate);
    } catch (err) {
      this.close();
      throw new Error('Cannot track window');
    }
  }

  private read(): string {
    const w = this.host;
    // Opening an external application can give that window focus. Only desktop
    // navigation may keep a visible workbench as the authorization owner.
    if (!w.isWindowShowing() || (!this.externalNavigation && !w.isFocused())) return '';
    const p = w.getWindowProperties();
    if (p.id !== this.id || !p.focusable || !p.touchable || p.isPrivacyMode || p.displayId === undefined) return '';
    const d = display.getDisplayByIdSync(p.displayId);
    return JSON.stringify([p.id, p.displayId, p.windowRect.left, p.windowRect.top, p.windowRect.width,
      p.windowRect.height, p.drawableRect.left, p.drawableRect.top, p.drawableRect.width, p.drawableRect.height,
      d.width, d.height, d.rotation, d.densityPixels]);
  }

  /** 系统授权框会占用一次焦点，期间仍监听窗口移动、换屏、隐藏和销毁。 */
  permissionPrompt(open: boolean): void {
    this.permissionFocus = open;
  }

  valid(): boolean {
    try { return !this.closed && this.signature === this.read(); } catch (err) { return false; }
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    try { this.host.off('windowEvent', this.lifecycle); } catch (err) {}
    try { this.host.off('windowRectChange', this.invalidate); } catch (err) {}
    try { this.host.off('displayIdChange', this.invalidate); } catch (err) {}
  }
}

/** Only the window owning this UIContext. Never substitute a display or another visible window. */
export async function captureOwnedWindow(context: UIContext, signal: Cancellation): Promise<ComponentFrame> {
  if (signal.isCancelled()) throw new Error('Cancelled');
  const binding = new WindowBinding(context, () => {});
  const off = signal.onCancel(() => binding.close());
  try {
    const map = await binding.host.snapshot();
    if (!binding.valid() || signal.isCancelled()) {
      await map.release();
      throw new Error('Window changed');
    }
    const frame = await encodeFrame(map);
    if (!binding.valid() || signal.isCancelled()) throw new Error('Window changed');
    return frame;
  } finally {
    off();
    binding.close();
  }
}
