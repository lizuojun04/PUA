import { isMainThread, getEnvironmentData, setEnvironmentData, workerData } from 'node:worker_threads';

if (process.platform === 'openharmony') {
  const internal = !isMainThread && (workerData?.dshOhosVirtualProcess?.protocol === 1 ||
    workerData?.dshOhosNodeScript?.protocol === 1);
  if (!internal) {
    const { installPluginResolution } = await import('./resolution.mjs');
    installPluginResolution();
  }
  if (isMainThread) {
    const { createPluginBackend } = await import('./backend.mjs');
    globalThis[Symbol.for('dsh.go.ohos.plugins')] ??= createPluginBackend();
  } else {
    const profileKey = '@deepseek-ai/dsh-app-boot/profile-resolution';
    if (internal) setEnvironmentData(profileKey, undefined);
    const registration = getEnvironmentData(profileKey);
    if (registration !== undefined) {
      const { profilePackageRoots } = await import('./store.mjs');
      if (registration.resolution.profileDir !== undefined) profilePackageRoots(registration.resolution.profileDir);
      await import('@deepseek-ai/dsh-app-boot/worker/profile-resolution-bootstrap');
    }
  }
}
