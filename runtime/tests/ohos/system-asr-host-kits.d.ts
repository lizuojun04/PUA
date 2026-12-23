import type { speechRecognizer } from '@kit.CoreSpeechKit';
export class SpeechKit {
  createEngine: (params: speechRecognizer.CreateEngineParams) => Promise<speechRecognizer.SpeechRecognitionEngine>;
}
export function loadSpeechKit(): Promise<SpeechKit>;
