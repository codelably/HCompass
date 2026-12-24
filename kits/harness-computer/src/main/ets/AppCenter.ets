import { LengthMetricsUnit, display, window } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { DisplaySession } from './DisplaySession';
import { NavigationInput, pause, captureStrip, Strip } from './VisualClick';

interface CenterFrame {
  map: image.PixelMap;
  width: number;
  height: number;
  scale: number;
  dock: number;
  windows: window.WindowLayoutInfo[];
  displayId: number;
}

async function centerFrame(session: DisplaySession, check: () => void): Promise<CenterFrame> {
  check();
  const d = display.getDefaultDisplaySync();
  const before = JSON.stringify(await window.getAllWindowLayoutInfo(d.id));
  const data = await session.next();
  check();
  const list = await window.getAllWindowLayoutInfo(d.id);
  const stack = JSON.stringify(list);
  const bottom = list.filter((w: window.WindowLayoutInfo) => {
    const r = w.windowRect;
    return r.left === 0 && r.width === d.width && r.top + r.height === d.height && r.height >= 36 && r.height <= d.height / 8;
  });
  if (d.rotation !== 0 || before !== stack || bottom.length !== 1) throw new Error('Dock');
  const bytes = new util.Base64Helper().decodeSync(data.slice('data:image/jpeg;base64,'.length));
  const src = image.createImageSource(bytes.buffer);
  try {
    const size = (await src.getImageInfo()).size;
    const scale = d.width / size.width;
    if ((scale !== 1 && scale !== 2) || d.height !== size.height * scale) throw new Error('Scale');
    check();
    const map = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    return { map, width: size.width, height: size.height, scale, dock: bottom[0].windowRect.height, windows: list, displayId: d.id };
  } finally { await src.release(); }
}

// Look for one blue four-tile launcher icon inside the system dock. Never
// assume its position: the dock re-centres when applications open and close.
function dockPoint(pixels: Uint8Array, width: number, height: number): number {
  if (height < 24 || pixels.length !== width * height * 4) throw new Error('Dock');
  // PixelMap.readPixels returns BGRA bytes on the tested PC system.
  const candidates: number[] = [];
  const gap = Math.round(height * 0.096);
  for (let x = Math.floor(width / 10); x < width * 0.75; x++) {
    let score = 0;
    for (let shift = -3; shift <= 3; shift++) {
      let hits = 0;
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          const offset = ((Math.floor(height / 2) + shift + dy * gap) * width + x + dx * gap) * 4;
          const red = pixels[offset + 2];
          const green = pixels[offset + 1];
          const blue = pixels[offset];
          if (Math.abs(dx) === 1 && Math.abs(dy) === 1 ?
            red > 130 && green > 175 && blue > 190 : red < 114 && blue > 160 && blue > red + 90 && green > 50) hits++;
        }
      }
      if (score < hits) score = hits;
    }
    if (score >= 24) candidates.push(x);
  }
  if (!candidates.length || candidates[candidates.length - 1] - candidates[0] > gap) throw new Error('Dock');
  return candidates[Math.floor(candidates.length / 2)];
}

async function launcherPoint(frame: CenterFrame): Promise<number[]> {
  const height = Math.floor(frame.dock / frame.scale);
  const pixels = new ArrayBuffer(frame.width * height * 4);
  await frame.map.readPixels({ pixels, offset: 0, stride: frame.width * 4,
    region: { x: 0, y: frame.height - height, size: { width: frame.width, height } } });
  const x = dockPoint(new Uint8Array(pixels), frame.width, height);
  return [x * frame.scale, frame.height * frame.scale - Math.ceil(frame.dock / 2),
    frame.width * frame.scale, frame.height * frame.scale];
}

interface Band {
  start: number;
  end: number;
}

interface Caption {
  width: number;
  height: number;
  ink: Uint8Array;
}

// Only render the requested name. Neither the launcher nor a catalogue of
// installed applications is passed to the model or persisted.
function renderName(name: string, font: number): Caption {
  const side = Math.round(font * 2);
  const ctx = new OffscreenCanvasRenderingContext2D(side * 12, side * 2,
    new RenderingContextSettings(true), LengthMetricsUnit.PX);
  ctx.font = 'normal ' + side.toString() + 'px sans-serif';
  ctx.textBaseline = 'middle';
  ctx.fillStyle = '#ffffff';
  const width = Math.ceil(ctx.measureText(name).width / 2);
  if (width < font || width > font * 9) throw new Error('Center name');
  ctx.fillText(name, 0, side);
  const data = ctx.getImageData(0, 0, width * 2, side * 2).data;
  const ink = new Uint8Array(width * side);
  for (let y = 0; y < side; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y * width * 2 + x) * 8 + 3;
      ink[y * width + x] = (data[i] + data[i + 4] + data[i + width * 8] + data[i + width * 8 + 4]) / 4;
    }
  }
  return { width, height: side, ink };
}

function bands(counts: Uint16Array, gap: number, minimum: number): Band[] {
  const rows: Band[] = [];
  for (let i = 0; i < counts.length; i++) {
    if (counts[i] < minimum) continue;
    if (!rows.length || i - rows[rows.length - 1].end > gap) rows.push({ start: i, end: i + 1 });
    else rows[rows.length - 1].end = i + 1;
  }
  return rows;
}

// Compare local contrast in each glyph-sized span. A long common prefix must
// never compensate for a different character at the end of a label.
function similarity(pixels: Uint8Array, width: number, x: number, y: number, name: Caption): number {
  const chunks = Math.max(1, Math.round(name.width * 2 / name.height));
  let worst = 1;
  for (let part = 0; part < chunks; part++) {
    let aa = 0;
    let bb = 0;
    let ab = 0;
    let a = 0;
    let b = 0;
    let count = 0;
    const left = Math.round(part * name.width / chunks);
    const right = Math.round((part + 1) * name.width / chunks);
    for (let j = Math.floor(name.height / 4); j < Math.ceil(name.height * 0.75); j++) {
      for (let i = left; i < right; i++) {
        const m = name.ink[j * name.width + i];
        const n = pixels[(y + j) * width + x + i];
        aa += m * m;
        bb += n * n;
        ab += m * n;
        a += m;
        b += n;
        count++;
      }
    }
    const spread = (aa - a * a / count) * (bb - b * b / count);
    if (spread <= 0) return 0;
    worst = Math.min(worst, (ab - a * b / count) / Math.sqrt(spread));
  }
  return worst;
}

function findIcon(pixels: Uint8Array, width: number, height: number, font: number, name: Caption): number[] {
  const rows = new Uint16Array(height);
  const edges = new Uint8Array(width * height);
  for (let y = Math.floor(height / 8); y < height * 0.90; y++) {
    for (let x = Math.floor(width / 20); x < width * 0.95; x++) {
      const i = y * width + x;
      if (Math.abs(pixels[i] - pixels[i - 1]) > 23) {
        rows[y]++;
        edges[i] = 1;
      }
    }
  }
  const lines = bands(rows, 1, 4);
  let pick: number[] = [];
  let matches = 0;
  for (let n = 1; n < lines.length; n++) {
    const line = lines[n];
    const icons = lines[n - 1];
    const top = line.start;
    if (icons.end - icons.start > font * 6 || line.end - top < font * 0.55 || line.end - top > font * 1.3 ||
      top - icons.end > font || icons.end - icons.start < font * 2) continue;
    const columns = new Uint16Array(width);
    for (let y = top; y < line.end; y++) {
      for (let x = 0; x < width; x++) columns[x] += edges[y * width + x];
    }
    for (const column of bands(columns, Math.floor(font * 0.6), 1)) {
      if (Math.abs(column.end - column.start - name.width) > font * 0.38) continue;
      const x = Math.floor((column.start + column.end) / 2);
      const y = Math.floor((icons.start + icons.end) / 2);
      // The matching line must have a visible icon directly above it.
      let detail = 0;
      for (let j = icons.start; j < icons.end; j++) {
        for (let i = x - Math.round(font * 2.5); i <= x + Math.round(font * 2.5); i++) detail += edges[j * width + i];
      }
      if (detail < font * 2) continue;
      let score = 0;
      for (let dy = -3; dy <= 3; dy++) {
        for (let dx = -3; dx <= 3; dx++) {
          score = Math.max(score, similarity(pixels, width, x + dx - Math.floor(name.width / 2),
            Math.floor((line.start + line.end - name.height) / 2) + dy, name));
        }
      }
      if (score > 0.52) matches++;
      if (score > 0.65) pick = [x, y];
    }
  }
  if (matches !== 1 || !pick.length) throw new Error('Center name');
  return pick;
}

interface Icon {
  spot: number[];
  pixels: Uint8Array;
  displayId: number;
}

function stableIcon(before: Icon, after: Icon): boolean {
  if (before.displayId !== after.displayId || JSON.stringify(before.spot) !== JSON.stringify(after.spot) ||
    !before.pixels.length || before.pixels.length !== after.pixels.length) return false;
  for (let i = 0; i < before.pixels.length; i++) {
    if (Math.abs(before.pixels[i] - after.pixels[i]) > 32) return false;
  }
  return true;
}

async function iconPoint(frame: CenterFrame, app: string): Promise<Icon> {
  const count = frame.width * frame.height;
  const raw = new ArrayBuffer(count * 4);
  await frame.map.readPixelsToBuffer(raw);
  const rgba = new Uint8Array(raw);
  const pixels = new Uint8Array(count);
  for (let i = 0; i < count; i++) {
    pixels[i] = (rgba[4 * i] + rgba[4 * i + 1] * 2 + rgba[4 * i + 2]) / 4;
  }
  const font = frame.dock / (4 * frame.scale);
  const point = findIcon(pixels, frame.width, frame.height, font, renderName(app, font));
  const radius = Math.ceil(font * 2.5);
  const left = point[0] - radius;
  const top = point[1] - radius;
  const side = radius * 2;
  if (left < 0 || top < 0 || left + side > frame.width || top + side > frame.height) throw new Error('Center name');
  const sample = new Uint8Array(side * side * 4);
  for (let row = 0; row < side; row++) {
    const offset = ((top + row) * frame.width + left) * 4;
    sample.set(rgba.subarray(offset, offset + side * 4), row * side * 4);
  }
  const spot = [point[0] * frame.scale, point[1] * frame.scale, frame.width * frame.scale, frame.height * frame.scale];
  return { spot, pixels: sample, displayId: frame.displayId };
}

interface Launch {
  title: string;
  frame: Strip;
}

async function appWindows(app: string): Promise<window.MainWindowInfo[]> {
  const id = display.getDefaultDisplaySync().id;
  return (await window.getAllMainWindowInfo()).filter((w: window.MainWindowInfo) =>
    w.displayId === id && w.showing && (w.label === app || (app === '浏览器' && w.label === '新标签页-浏览器')));
}

// The launcher hides ordinary windows. Reject the desktop, another window,
// a search overlay covering the grid or a changed display before selection.
async function panel(session: DisplaySession, app: string, dock: number[], check: () => void): Promise<Icon> {
  const frame = await centerFrame(session, check);
  try {
    const windows = frame.windows;
    if (windows.length > 2 || (windows.length === 2 && (windows[0].windowRect.top < frame.height * frame.scale * 0.8 ||
      windows[0].windowRect.top + windows[0].windowRect.height !== windows[1].windowRect.top)) ||
      JSON.stringify(dock) !== JSON.stringify(await launcherPoint(frame))) throw new Error('Center changed');
    check();
    return await iconPoint(frame, app);
  } finally { await frame.map.release(); }
}

export async function openApplication(session: DisplaySession, host: number, app: string, input: NavigationInput,
  find: boolean, check: () => void, progress: (message: string) => void, submitted: () => void): Promise<Launch> {
  const screen = display.getDefaultDisplaySync();
  const current = (): void => {
    check();
    input.check();
    const d = display.getDefaultDisplaySync();
    if (d.id !== screen.id || d.width !== screen.width || d.height !== screen.height ||
      d.rotation !== screen.rotation || d.densityPixels !== screen.densityPixels) throw new Error('Changed');
  };
  const previous = await appWindows(app);
  if (previous.length > 1 || previous[0]?.windowId === host) throw new Error('No unique window');
  progress('正在定位应用中心');
  const locate = async (): Promise<number[]> => {
    const frame = await centerFrame(session, current);
    try { return await launcherPoint(frame); } finally { await frame.map.release(); }
  };
  const dock = await locate();
  await input.openCenter(current, async (): Promise<number[]> => {
    const fresh = await locate();
    if (JSON.stringify(fresh) !== JSON.stringify(dock)) throw new Error('Dock');
    return fresh;
  }, submitted);
  progress('正在本机查找「' + app + '」');
  await pause(2800);
  const icon = await panel(session, app, dock, current);
  current();
  const fresh = await panel(session, app, dock, current);
  current();
  if (!stableIcon(icon, fresh)) throw new Error('Center changed');
  input.chooseCenter(fresh.spot, submitted);
  progress('正在核对「' + app + '」窗口');
  // A cold start can show a splash screen. Retry observation only, never input.
  for (let i = 0; i < 5; i++) {
    await pause(i === 0 ? 1500 : 600);
    current();
    const matches = await appWindows(app);
    if (!matches.length) continue;
    const w = matches[0];
    if (matches.length !== 1 || w.windowId <= 0 || w.windowId === host ||
      (previous.length && previous[0].windowId !== w.windowId)) break;
    try {
      const frame = await captureStrip(session, false, current, w.label, 0, w.windowId, true, undefined, !find);
      current();
      const after = await appWindows(app);
      current();
      if (after.length !== 1 || after[0].windowId !== w.windowId || after[0].label !== w.label) break;
      return { title: w.label, frame };
    } catch (err) { current(); }
  }
  throw new Error('Center window');
}
