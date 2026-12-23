import { VoiceFailure } from './VoiceTypes';

export class VoiceMicToken {
  readonly role: string;
  readonly close: () => Promise<void>;
  readonly retired?: () => boolean;
  constructor(role: string, close: () => Promise<void>, retired?: () => boolean) {
    this.role = role; this.close = close; this.retired = retired;
  }
}

export class VoiceMicLease {
  private static held?: VoiceMicToken;
  private static taking: boolean = false;
  static permissionOpen: boolean = false;

  static assertDictationAvailable(): void {
    if (VoiceMicLease.taking || VoiceMicLease.held?.role === 'dictation') {
      throw new VoiceFailure('busy', '上一语音会话尚未释放麦克风。', 8);
    }
  }

  static async dictation(token: VoiceMicToken): Promise<void> {
    if (VoiceMicLease.taking || VoiceMicLease.held?.role === 'dictation') {
      throw new VoiceFailure('busy', '上一语音会话尚未释放麦克风。', 8);
    }
    VoiceMicLease.taking = true;
    try {
      const previous = VoiceMicLease.held;
      if (previous) await previous.close();
      if (VoiceMicLease.held) throw new VoiceFailure('busy', '上一语音会话尚未释放麦克风。', 8);
      VoiceMicLease.held = token;
    } finally { VoiceMicLease.taking = false; }
  }
  static plugin(token: VoiceMicToken): boolean {
    if (VoiceMicLease.taking || VoiceMicLease.held) return false;
    VoiceMicLease.held = token; return true;
  }
  static async retryRetiredDictation(): Promise<void> {
    const token = VoiceMicLease.held;
    if (token?.role === 'dictation' && token.retired?.() === true) await token.close();
  }
  static release(token: VoiceMicToken): void {
    if (VoiceMicLease.held === token) VoiceMicLease.held = undefined;
  }
}
