import hilog from '@ohos.hilog';
import { ohosThermal } from './OhosThermalState';

const TICK_MS: number = 80;
const LEASE_TICKS: number = 50;

export class OhosFrameRateKeeper {
  private mode: string = 'auto';
  private active: boolean = false;
  private visible: boolean = false;
  private closed: boolean = false;
  private lease: number = 0;
  private timer: number | null = null;
  private dispatch: () => boolean;
  private observer: () => void = (): void => { this.update('thermal'); };

  constructor(dispatch: () => boolean) {
    this.dispatch = dispatch;
    ohosThermal.subscribe(this.observer);
  }

  setMode(mode: string): void {
    this.mode = mode;
    this.active = false;
    this.update('mode ' + mode);
  }

  setActive(active: boolean): void {
    this.active = active;
    this.lease = LEASE_TICKS;
    this.update(active ? 'active' : 'inactive');
  }

  setVisible(visible: boolean): void {
    this.visible = visible;
    if (!visible) this.active = false;
    this.update(visible ? 'foreground' : 'background');
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    ohosThermal.unsubscribe(this.observer);
    this.update('detached');
  }

  private update(reason: string): void {
    const wanted = this.mode === 'max' || (this.mode === 'auto' && this.active);
    const run = wanted && this.visible && !this.closed && ohosThermal.snapshot().get('lightweight') !== true;
    if (run === (this.timer !== null)) return;
    hilog.info(0x3F00, 'DshFrameRate', '%{public}s: %{public}s', run ? 'start' : 'stop', reason);
    if (run) {
      this.timer = setInterval((): void => { this.tick(); }, TICK_MS);
      this.lease = LEASE_TICKS;
      this.fire();
    } else {
      clearInterval(this.timer!);
      this.timer = null;
    }
  }

  private tick(): void {
    if (this.mode === 'auto' && --this.lease <= 0) {
      this.active = false;
      this.update('no renewal');
      return;
    }
    this.fire();
  }

  private fire(): void {
    let asked = false;
    try { asked = this.dispatch(); } catch (_) {  }
    if (!asked) this.close();
  }
}
