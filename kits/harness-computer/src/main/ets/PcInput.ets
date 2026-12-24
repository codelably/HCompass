import { UIContext } from '@kit.ArkUI';
import { LLM } from '@codelably/harness-llm';
import { ActionProposal, ActionResult, ComputerSession, Control, Disclosure, Observation, Surface } from './Computer';
import { WindowBinding } from './OwnedWindow';
import nativeInput from 'libhcwindow.so';

export type PcAction = 'click' | 'left' | 'right';
export type PcAuthorization = 'ready' | 'stale' | 'denied' | 'unavailable';

export interface PcControl extends Control {
  /** 由宿主登记的 ArkUI .id()，只允许无遮挡的普通可逆控件。 */
  nodeId: string;
  action: PcAction;
  /** 同步检查可见性、绑定和业务状态。方向键必须额外检查键盘焦点属于目标。 */
  ready: () => boolean;
  /** 回读实际变化，不能只返回事件投递结果。 */
  verify: () => Promise<boolean>;
}

export interface PcTarget {
  context: UIContext;
  name: string;
  revision: () => number;
  controls: PcControl[];
  /** 仅发送用户核对过的当前业务状态，不拼接到用户指令。 */
  state?: string;
}

interface Location {
  node: number;
  x: number;
  y: number;
  width: number;
  height: number;
}

function locate(binding: WindowBinding, control: PcControl): Location | undefined {
  const context = binding.host.getUIContext();
  const node = context.getFrameNodeById(control.nodeId);
  if (!node || !node.isAttached() || !node.isVisible() || node.getUniqueId() < 0) return undefined;
  const info = context.getComponentUtils().getRectangleById(control.nodeId);
  const rect = binding.rect;
  const w = info.size.width;
  const h = info.size.height;
  const x = info.screenOffset.x;
  const y = info.screenOffset.y;
  // FrameNode returns vp. ComponentUtils and Input Kit use physical pixels.
  const point = node.getPositionToScreenWithTransform();
  const screenX = context.vp2px(point.x);
  const screenY = context.vp2px(point.y);
  if (![x, y, w, h, screenX, screenY, info.windowOffset.x, info.windowOffset.y].every((v: number) => Number.isFinite(v)) || w < 2 || h < 2 ||
    x < rect.left || y < rect.top || x + w > rect.left + rect.width || y + h > rect.top + rect.height ||
    Math.abs(x - rect.left - info.windowOffset.x) > 1 || Math.abs(y - rect.top - info.windowOffset.y) > 1 ||
    Math.abs(x - screenX) > 1 || Math.abs(y - screenY) > 1 ||
    info.rotate.angle !== 0 || info.scale.x !== 1 || info.scale.y !== 1) return undefined;
  return { node: node.getUniqueId(), x: Math.floor(x + w / 2), y: Math.floor(y + h / 2), width: w, height: h };
}

function kind(action: PcAction): number {
  if (action === 'click') return 0;
  if (action === 'left') return 1;
  return action === 'right' ? 2 : -1;
}

/** 一次提案、一次授权、一次审批。模型只返回控件 ID，不能指定窗口、坐标、键值或文字。 */
export class PcInputSession {
  private readonly context: UIContext;
  private readonly name: string;
  private readonly state?: string;
  private readonly revision: () => number;
  private readonly controls: PcControl[];
  private readonly session: ComputerSession;
  private binding?: WindowBinding;
  private initialRevision: number = -1;
  private original: string = '';
  private locations: Location[] = [];
  private lease: number = 0;
  private timer: number = -1;
  private expires: number = 0;
  private phase: string = 'new';
  private revoked: boolean = true;

  constructor(client: LLM, target: PcTarget) {
    this.context = target.context;
    this.name = target.name;
    this.state = target.state;
    this.revision = target.revision;
    if (!target.controls.length || target.controls.length > 32) throw new Error('Invalid controls');
    this.controls = target.controls.map((c: PcControl): PcControl => {
      if (!c.nodeId.trim() || kind(c.action) < 0) throw new Error('Invalid action');
      const label = c.action === 'click' ? '点击' : c.action === 'left' ? '左方向键' : '右方向键';
      return { id: c.id, label: label + ' · ' + c.label, nodeId: c.nodeId,
        action: c.action, ready: c.ready, verify: c.verify };
    });
    const surface: Surface = {
      observe: async (): Promise<Observation | undefined> => this.observe(),
      activate: (_target: string, _revision: string, id: string): boolean => this.dispatch(id),
      verify: async (_target: string, id: string): Promise<boolean> => {
        const c = this.controls.find((item: PcControl) => item.id === id);
        return !!c && this.revoked && await c.verify() === true && this.binding?.valid() === true;
      }
    };
    this.session = new ComputerSession(client, surface);
  }

  private observe(): Observation | undefined {
    const w = this.binding;
    if (!w || !w.valid()) return undefined;
    const revision = this.revision();
    if (!Number.isSafeInteger(revision) || revision < 0) return undefined;
    const locations: Location[] = [];
    const controls: Control[] = [];
    for (const c of this.controls) {
      if (c.ready() !== true) return undefined;
      const p = locate(w, c);
      if (!p) return undefined;
      locations.push(p);
      controls.push({ id: c.id, label: c.label });
    }
    const positions = JSON.stringify(locations);
    if (!this.original) {
      this.original = positions;
      this.initialRevision = revision;
    }
    if (this.initialRevision !== revision) return undefined;
    if (this.original !== positions || !w.valid() || this.revision() !== revision) return undefined;
    this.locations = locations;
    return { target: this.name, revision: revision.toString(), state: this.state, controls };
  }

  async propose(goal: string, preview: (request: Disclosure) => Promise<boolean>): Promise<ActionProposal | undefined> {
    if (this.phase !== 'new' || typeof nativeInput.request !== 'function' || !canIUse('SystemCapability.MultimodalInput.Input.Core')) return undefined;
    this.phase = 'proposing';
    try {
      this.binding = new WindowBinding(this.context, () => this.stop());
      const proposal = await this.session.propose(goal, preview);
      if (!proposal || !this.binding.valid()) return undefined;
      this.expires = proposal.expiresAt;
      this.phase = 'proposed';
      this.timer = setTimeout(() => this.stop(), Math.max(0, this.expires - Date.now()));
      return proposal;
    } finally {
      if (!this.expires) this.stop();
    }
  }

  private fresh(): boolean {
    const now = Date.now();
    return this.phase !== 'closed' && now < this.expires && now >= this.expires - 30000;
  }

  /** 仅从用户点击授权入口调用。弹窗会抢焦点，获得授权后重新绑定，绝不直接执行。 */
  async authorize(): Promise<PcAuthorization> {
    if (this.phase !== 'proposed' || !this.binding) return 'stale';
    this.phase = 'requesting';
    const before = this.binding;
    try {
      if (!this.fresh() || !this.observe()) return 'stale';
      before.permissionPrompt(true);
      this.lease = nativeInput.request(before.id);
      if (this.lease <= 0) return 'unavailable';
      let waitingForFocus = 0;
      for (let i = 0; i < 300 && this.fresh(); i++) {
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
        if (!this.fresh() || !this.lease) return 'stale';
        const state = nativeInput.status(this.lease);
        if (state === 1) continue;
        if (state !== 2) return state === 0 ? 'denied' : 'unavailable';
        if (!before.host.isFocused()) {
          if (++waitingForFocus > 5) return 'stale';
          continue;
        }
        before.permissionPrompt(false);
        if (!this.fresh() || !this.observe()) return 'stale';
        this.phase = 'armed';
        return 'ready';
      }
      return 'stale';
    } catch (err) { return 'unavailable'; }
    finally { if (this.phase !== 'armed') this.stop(); }
  }

  private release(): void {
    const token = this.lease;
    this.lease = 0;
    if (token > 0) {
      try { this.revoked = nativeInput.revoke(token) === 0; }
      catch (err) { this.revoked = false; }
    }
  }

  private dispatch(id: string): boolean {
    const index = this.controls.findIndex((item: PcControl) => item.id === id);
    const w = this.binding;
    if (this.phase !== 'executing' || !w || index < 0 || !this.fresh() || !this.observe()) return false;
    const point = this.locations[index];
    if (!point || nativeInput.status(this.lease) !== 2 || !this.fresh() || !w.valid()) return false;
    const result = nativeInput.dispatch(this.lease, w.id, kind(this.controls[index].action), point.x, point.y);
    this.release();
    if (result > 0 || !this.revoked) throw new Error('Uncertain input');
    return result === 0;
  }

  /** 确认后会再次同步核对前台、布局、版本和系统授权。未验证时不得自动重试。 */
  async execute(confirm: (action: ActionProposal) => Promise<boolean>): Promise<ActionResult> {
    if (this.phase !== 'armed') return 'stale';
    this.phase = 'executing';
    try {
      if (!this.fresh() || !this.observe() || nativeInput.status(this.lease) !== 2) return 'stale';
      return await this.session.execute(confirm);
    } finally { this.stop(); }
  }

  stop(): void {
    this.phase = 'closed';
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    this.session.stop();
    this.binding?.close();
    this.release();
  }
}
