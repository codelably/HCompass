export interface WindowSample {
  code: number;
  surface?: string;
}

export function start(display: boolean): number;
export function read(id: number): WindowSample;
export function stop(id: number): void;

export function request(windowId: number): number;
export function writeDocument(dir: number, name: string, create: boolean, before: ArrayBuffer, after: ArrayBuffer): number;
export function requestDesktop(windowId: number, first: number, second: number): number;
export function requestDesktopCenter(windowId: number, find: number): number;
export function requestCenter(windowId: number, find: number): number;
export function chooseCenter(lease: number, x: number, y: number, width: number, height: number): number;
export function bindLaunched(lease: number, target: number): number;
export function openCenter(lease: number, x: number, y: number, width: number, height: number): number;
export function requestNavigation(windowId: number, target: number): number;
export function requestSelection(windowId: number, first: number, second: number): number;
export function status(lease: number): number;
export function revoke(lease: number): number;
export function clickVisible(lease: number, target: number, kind: number, left: number, top: number,
  width: number, height: number, x: number, y: number): number;
export function nextDrag(lease: number): number;
export function nextField(lease: number): number;
export function actVisible(lease: number, target: number, kind: number, left: number, top: number,
  width: number, height: number, x: number, y: number, label: string, stack: number[], untitled: boolean, text?: string | number | number[]): number;
export function dispatch(lease: number, windowId: number, action: number, x: number, y: number): number;
