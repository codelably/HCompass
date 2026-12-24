import { UIContext } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';

export interface CropRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface ComponentFrame {
  data: string;
  /** 相对原始组件左上角的物理像素，非 vp。 */
  region: CropRect;
}

/** 仅取宿主指定的 ArkUI 组件。敏感元素必须在取图前排除，裁剪失败禁止回退整图。 */
export async function captureComponent(context: UIContext, id: string, crop?: CropRect): Promise<ComponentFrame> {
  if (!id.trim()) throw new Error('Missing component');
  return encodeFrame(await context.getComponentSnapshot().get(id), crop);
}

/** 只将第一帧可见像素重新编码给模型，预览与实际发送共用这份数据。 */
export async function prepareScreenshot(data: ArrayBuffer): Promise<ComponentFrame> {
  if (data.byteLength < 12 || data.byteLength > 1048576) throw new Error('Invalid image size');
  const source = image.createImageSource(data);
  try {
    const info = await source.getImageInfo();
    if (info.size.width * info.size.height > 8388608 || info.size.width < 1 || info.size.height < 1) {
      throw new Error('Invalid image dimensions');
    }
    return await encodeFrame(await source.createPixelMap());
  } finally { await source.release(); }
}

export async function encodeFrame(map: image.PixelMap, crop?: CropRect): Promise<ComponentFrame> {
  try {
    const size = (await map.getImageInfo()).size;
    const region: CropRect = { x: crop?.x ?? 0, y: crop?.y ?? 0,
      width: crop?.width ?? size.width, height: crop?.height ?? size.height };
    if (!Number.isSafeInteger(region.x) || !Number.isSafeInteger(region.y) ||
      !Number.isSafeInteger(region.width) || !Number.isSafeInteger(region.height) ||
      region.x < 0 || region.y < 0 || region.width < 1 || region.height < 1 ||
      region.x + region.width > size.width || region.y + region.height > size.height ||
      region.width * region.height > 8388608) throw new Error('Invalid frame region');
    if (crop) await map.crop({ x: region.x, y: region.y, size: { width: region.width, height: region.height } });
    const packer = image.createImagePacker();
    try {
      const bytes = await packer.packToData(map, { format: 'image/jpeg', quality: 90 });
      if (bytes.byteLength > 1048576) throw new Error('Frame exceeds 1 MiB');
      const data = 'data:image/jpeg;base64,' + new util.Base64Helper().encodeToStringSync(new Uint8Array(bytes));
      return { data, region };
    } finally { await packer.release(); }
  } finally { await map.release(); }
}
