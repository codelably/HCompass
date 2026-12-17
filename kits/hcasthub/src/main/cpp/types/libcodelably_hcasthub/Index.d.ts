export const start: (surface: string, dir: string, name: string,
  callback: (event: string, sessionId: string, first: number, second: number) => void) => Promise<void>;
export const stop: () => Promise<void>;
export const disconnect: (sessionId: string) => boolean;
