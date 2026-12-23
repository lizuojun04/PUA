import { SandboxProvider } from '@deepseek-ai/dsh-sandbox';

export default class OhSandboxProvider extends SandboxProvider {
  static inject = ['subprocess'];
  constructor(ctx) {
    if (process.platform !== 'openharmony' && globalThis[Symbol.for('dsh.go.ohos.sim')] !== true) throw new Error('鸿蒙沙箱后端只能由鸿蒙 profile 或仿真显式启用');
    super(ctx);
  }
  async confine(argv, policy, signal) {
    return {
      argv: this.ctx.subprocess.prepare(argv, policy, signal),
      enforcement: 'partial',
      denialSignatures: ['OHOS_SANDBOX_DENIED', 'EACCES', 'permission denied'],
      runnerFailureRules: [],
    };
  }
}
