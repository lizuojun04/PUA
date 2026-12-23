Object.defineProperty(process, 'platform', { value: 'openharmony' });
delete globalThis.WebAssembly;
const { installFetch } = await import('../../../runtime/ohos/net/fetch.mjs');
installFetch();
