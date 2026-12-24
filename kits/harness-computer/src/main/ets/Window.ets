import { deviceInfo } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { Cancellation } from '@codelably/harness-llm';
import { supportsComputer } from './Computer';
import { ComponentFrame, encodeFrame } from './Capture';
import nativeWindow from 'libhcwindow.so';

export function computerAvailable(): boolean {
  return supportsComputer(deviceInfo.deviceType) && deviceInfo.sdkApiVersion >= 23 &&
    canIUse('SystemCapability.Multimedia.Media.AVScreenCapture');
}

/** 仅允许显式请求主屏。默认严格限于系统选择的窗口。取消、超时、遮蔽和不确定的选源都不产生可发送内容。 */
export async function captureWindow(signal: Cancellation, scope: 'window' | 'display' = 'window'): Promise<ComponentFrame> {
  if (signal.isCancelled() || !computerAvailable()) throw new Error('Unavailable');
  const id = nativeWindow.start(scope === 'display');
  if (id === -3 && scope === 'window') throw new Error('Picker unavailable');
  if (id <= 0) throw new Error('Window start ' + id);
  let released = false;
  const stop = (): void => {
    if (released) return;
    released = true;
    nativeWindow.stop(id);
  };
  const off = signal.onCancel(stop);
  let map: image.PixelMap | undefined;
  let attempts = 0;
  try {
    for (let i = 0; i < 300 && !signal.isCancelled(); i++) {
      const current = nativeWindow.read(id);
      if (current.code) throw new Error('Capture closed');
      if (current.surface && ++attempts > 2) {
        if (attempts > 45) break;
        try {
          // 首帧可能尚未提交给系统，只等待同一个授权源。
          map = await image.createPixelMapFromSurface(current.surface);
        } catch (error) {
          map = undefined;
        }
        if (map) {
          const after = nativeWindow.read(id);
          if (signal.isCancelled() || after.code || current.surface !== after.surface) {
            await map.release();
            throw new Error('Capture revoked');
          }
          break;
        }
      }
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
    }
  } finally {
    off();
    stop();
  }
  if (!map) throw new Error('No visible frame');
  const frame = await encodeFrame(map);
  if (signal.isCancelled()) throw new Error('Cancelled');
  return frame;
}
