import { common } from '@kit.AbilityKit';
import { display, UIContext, window } from '@kit.ArkUI';
import { RequestSignal } from '@codelably/harness-llm';
import { DisplaySession } from './DisplaySession';
import { authorizeWindows, captureStrip, discoverWindows, visibleDesktop, ClickPreview, NavigationInput, VisibleArea, WindowCandidate } from './VisualClick';
import { editDocument } from './DesktopFile';
import { DesktopActions, DocumentEdit, EventDraft } from './DesktopAgent';
import { openApplication } from './AppCenter';
import { addAppointment, AppointmentBook } from './Appointment';

function containsPoint(item: WindowCandidate, x: number, y: number): boolean {
  const r = item.location.rect;
  const v = item.location.exposed;
  const hit = (part: window.Rect): boolean =>
    x >= part.left && x < part.left + part.width && y >= part.top && y < part.top + part.height;
  return hit(r) && (!v || v.some(hit));
}

/** Resolve model coordinates against the frame it saw. Only native code may select a window ID. */
export class DesktopDriver implements DesktopActions {
  private readonly context: common.UIAbilityContext;
  private readonly ui: UIContext;
  private readonly session: DisplaySession;
  private readonly signal: RequestSignal;
  private readonly check: () => void;
  private readonly submitted: () => void;
  private readonly progress: (label: string) => void;
  private input?: NavigationInput;
  private bound: number[] = [];
  private windowGrant: boolean = false;
  private viewing: boolean = false;
  private fieldTarget: string = '';
  private areas: VisibleArea[] = [];
  private lastTarget?: WindowCandidate;
  private dragged: boolean = false;
  private hostPosition?: window.Rect;
  private hostDisplay: number = -1;
  private hostWidth: number = 0;
  private hostHeight: number = 0;
  private readonly book: AppointmentBook = new AppointmentBook();

  constructor(context: common.UIAbilityContext, ui: UIContext, session: DisplaySession, signal: RequestSignal,
    check: () => void, progress: (label: string) => void, submitted: () => void) {
    this.context = context;
    this.ui = ui;
    this.session = session;
    this.signal = signal;
    this.check = check;
    this.progress = progress;
    this.submitted = submitted;
    session.recover = async (): Promise<string> => {
      const host = await this.windows();
      this.progress('主屏暂无图像，正在读取应用窗口的可见区域');
      return visibleDesktop(host, this.check, (areas: VisibleArea[]) => { this.areas = areas; }, this.session.hostRect);
    };
  }

  get partial(): boolean { return this.session.partial; }
  get visibleAreas(): VisibleArea[] { return this.partial ? this.areas : []; }

  get workbench(): VisibleArea | undefined {
    const r = this.hostPosition;
    if (!r) return undefined;
    return { side: '工作台', left: Math.round(r.left * 1000 / this.hostWidth), top: Math.round(r.top * 1000 / this.hostHeight),
      right: Math.round((r.left + r.width) * 1000 / this.hostWidth), bottom: Math.round((r.top + r.height) * 1000 / this.hostHeight) };
  }

  async frame(): Promise<string> {
    this.hostPosition = undefined;
    try {
      let data = '';
      for (let i = 0; i < 3; i++) {
        try {
          data = await this.session.next();
          break;
        } catch (err) {
          // A moving window may still be settling. Retry the read, never the gesture.
          if ((err as Error).message !== 'Changed' || i === 2) throw new Error((err as Error).message);
          await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 240); });
          this.check();
        }
      }
      this.viewing = true;
      return data;
    } finally {
      // The shared image may omit our own window or contain no visible targets.
      // Only expose geometry. The model cannot inject input into workbench controls.
      if (this.session.active) {
        const d = display.getDefaultDisplaySync();
        const props = window.findWindow(this.ui.getWindowName() ?? '').getWindowProperties();
        if (props.displayId === d.id && d.width > 1 && d.height > 1) {
          this.hostPosition = props.windowRect;
          this.hostDisplay = d.id;
          this.hostWidth = d.width;
          this.hostHeight = d.height;
        }
      }
    }
  }

  async moveWorkbench(x: number, y: number): Promise<void> {
    this.check();
    const host = window.findWindow(this.ui.getWindowName() ?? '');
    const props = host.getWindowProperties();
    const d = display.getDefaultDisplaySync();
    const r = this.hostPosition;
    if (!this.session.active || !r || this.hostDisplay !== d.id || props.displayId !== d.id ||
      this.hostWidth !== d.width || this.hostHeight !== d.height ||
      JSON.stringify(props.windowRect) !== JSON.stringify(r)) throw new Error('Changed');
    // Keep the stop control reachable, including when the OS enforces a minimum size.
    const left = Math.max(0, Math.min(d.width - r.width, Math.round(x * d.width / 1000)));
    const top = Math.max(0, Math.min(d.height - r.height, Math.round(y * d.height / 1000)));
    if (r.left === left && r.top === top) throw new Error('Unchanged');
    this.close();
    this.check();
    this.submitted();
    await host.moveWindowTo(left, top);
    this.check();
  }

  // Ask for sharing while the host is still in front. Never upload this pre-launch frame.
  private async beforeLaunch(): Promise<void> {
    if (!this.viewing) {
      this.progress('等待系统共享主屏');
      try { await this.frame(); }
      catch (error) {
        if ((error as Error).message !== 'No visible windows') throw new Error((error as Error).message);
      }
    }
    this.check();
    this.submitted();
  }

  detail(frame: string, region: string): Promise<string> { return this.session.detail(frame, region); }

  document(edit: DocumentEdit, review: (title: string, detail: string, button: string) => Promise<boolean>): Promise<string> {
    this.close();
    return editDocument(this.context, edit, this.check, this.submitted, review);
  }

  event(draft: EventDraft): Promise<string> {
    return addAppointment(this.context, draft, this.check, this.submitted);
  }

  lookup(start: number, end: number): Promise<EventDraft[]> {
    return this.book.lookup(this.context, start, end, this.check);
  }

  change(index: number, replacement: EventDraft | undefined): Promise<string> {
    return this.book.change(index, replacement, this.check, this.submitted);
  }

  private async windows(): Promise<number> {
    this.check();
    if (!this.windowGrant && !this.session.windowsAuthorized) {
      this.progress('正在申请目标窗口核对权限');
      await authorizeWindows(this.context, this.check);
      this.windowGrant = true;
    }
    this.check();
    const props = window.findWindow(this.ui.getWindowName() ?? '').getWindowProperties();
    this.session.hostRect = props.windowRect;
    return props.id;
  }

  async app(name: string): Promise<void> {
    this.close();
    this.check();
    const bundleName = name === '日历' || name === '系统日历' ? 'com.huawei.hmos.calendar' :
      name === '浏览器' || name === '华为浏览器' ? 'com.huawei.hmos.browser' :
      name === '文件管理' || name === '文件管理器' ? 'com.huawei.hmos.filemanager' : '';
    if (bundleName) {
      await this.beforeLaunch();
      // An implicit home intent can resolve to a preview extension instead of the PC main window.
      await this.context.startAbility({ bundleName, abilityName: 'MainAbility' });
      return;
    }
    const host = await this.windows();
    const input = new NavigationInput(this.ui, this.signal, host, 0, 0, true);
    this.input = input;
    try {
      const result = await openApplication(this.session, host, name, input, true,
        this.check, this.progress, this.submitted);
      this.check();
      input.bindLaunched(result.frame.location.id);
      this.bound = [result.frame.location.id];
    } finally {
      if (!this.bound.length) this.close();
    }
  }

  async url(address: string): Promise<void> {
    this.close();
    this.check();
    await this.beforeLaunch();
    await this.context.startAbility({ action: 'ohos.want.action.viewData', uri: address });
  }

  preview(frame: string, x: number, y: number): ClickPreview {
    const d = display.getDefaultDisplaySync();
    return { data: frame, point: { x, y, label: '目标' }, ratio: d.width / d.height, step: 1 };
  }

  async windowResult(): Promise<string> {
    const last = this.lastTarget;
    this.lastTarget = undefined;
    if (!last) return '';
    this.check();
    const list = await window.getAllMainWindowInfo();
    this.check();
    const current = list.find((w: window.MainWindowInfo) => w.windowId === last.location.id);
    if (!current) return '刚操作的窗口已不在系统主窗口列表中。请结合目标核实，不能推断进程已退出。';
    if (!current.showing) return '刚操作的窗口仍在系统列表中，当前未显示。请区分隐藏、最小化与关闭。';
    if (this.dragged) {
      const list = await window.getAllWindowLayoutInfo(last.location.display);
      this.check();
      const old = last.location.rect;
      if (list.some((item: window.WindowLayoutInfo) => item.windowRect.left === old.left && item.windowRect.top === old.top &&
        item.windowRect.width === old.width && item.windowRect.height === old.height)) {
        return '原位置仍有相同大小的窗口。若要移窗，请核实是否拖到了标签或控件，尝试其他标题栏空白处。';
      }
      return '原窗口布局已变化。请按新画面重新定位。';
    }
    return '系统仍报告刚操作的窗口可见。请根据新画面判断结果，检查是否出现保存提示或控件变化。';
  }

  async pointer(frame: string, x: number, y: number, direction: string, text?: string,
    endX?: number, endY?: number): Promise<void> {
    const host = await this.windows();
    const view = await discoverWindows(this.session, host, this.check, frame);
    this.check();
    if (!view.windows.length) throw new Error('No unique window');
    const dx = Math.round(x * (view.windows[0].location.width - 1) / 1000);
    const dy = Math.round(y * (view.windows[0].location.height - 1) / 1000);
    const hits = view.windows.filter((item: WindowCandidate) => containsPoint(item, dx, dy));
    if (hits.length !== 1) throw new Error('Outside');
    const selected = hits[0];
    const w = selected.location;
    const drag = direction === 'drag';
    const point = [dx, dy];
    if (drag) {
      if (endX === undefined || endY === undefined || !Number.isInteger(endX) || !Number.isInteger(endY) ||
        endX < 0 || endX > 1000 || endY < 0 || endY > 1000 || text !== undefined) throw new Error('Outside');
      point.push(Math.round(endX * (w.width - 1) / 1000), Math.round(endY * (w.height - 1) / 1000));
      if (dx === point[2] && dy === point[3]) throw new Error('Unchanged');
    }
    const source = await captureStrip(this.session, false, this.check, selected.title, w.untitled ? host : 0,
      w.id, true, { layout: w.stack, data: frame, displayId: w.display });
    this.check();
    if (JSON.stringify(source.location) !== JSON.stringify(w)) throw new Error('Changed');
    if (this.input && !this.bound.includes(w.id)) this.close();
    if (!this.input) {
      const other = view.windows.find((item: WindowCandidate) => item.location.id !== w.id);
      const second = other?.location.id ?? 0;
      this.input = new NavigationInput(this.ui, this.signal, host, w.id, second, true);
      this.bound = [w.id, second];
    }
    const identity = JSON.stringify([w.id, w.display, w.rect.left, w.rect.top, w.rect.width, w.rect.height, dx, dy]);
    if (direction === 'enter' && (!this.fieldTarget || this.fieldTarget !== identity)) throw new Error('Field changed');
    this.fieldTarget = '';
    this.progress('正在核对窗口与输入授权');
    await this.input.send(this.session, selected.title, source, drag ? 10 : direction === 'down' ? 4 : direction === 'up' ? 5 : direction === 'enter' ? 9 : 3,
      point, this.check, this.submitted, text, direction === 'commit');
    if (text !== undefined) this.fieldTarget = identity;
    if (text === undefined && (!direction || drag)) {
      this.lastTarget = selected;
      this.dragged = drag;
    }
  }

  close(): void {
    this.fieldTarget = '';
    const input = this.input;
    this.input = undefined;
    this.bound = [];
    if (input && !input.close()) throw new Error('Revoke');
  }
}
