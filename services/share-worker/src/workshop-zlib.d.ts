declare module 'node:zlib' {
  export function inflateSync(bytes: Uint8Array, options: { maxOutputLength: number }): Uint8Array;
  export function inflateRawSync(bytes: Uint8Array, options: { maxOutputLength: number; info: true }): { buffer: Uint8Array; engine: { bytesWritten: number } };
}
