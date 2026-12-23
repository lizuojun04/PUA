import deviceInfo from '@ohos.deviceInfo';
import hilog from '@ohos.hilog';
import image from '@ohos.multimedia.image';
import resourceManager from '@ohos.resourceManager';
import {
  Any, FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel, MethodResult
} from '@ohos/flutter_ohos';
import { nativeHostState } from '../runtime/NativeHost';

function inactive(): Map<string, Any> {
  const reply: Map<string, Any> = new Map<string, Any>();
  reply.set('active', false);
  return reply;
}

export default class LaunchPlugin implements FlutterPlugin, MethodCallHandler {
  private channel?: MethodChannel;
  private manager?: resourceManager.ResourceManager;
  private readonly wait: number;

  constructor(wait: number = 600) { this.wait = wait; }

  getUniqueClassName(): string { return 'DshLaunchPlugin'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.manager = binding.getApplicationContext().resourceManager;
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'dsh/launch');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = undefined;
    this.manager = undefined;
  }

  private async describe(manager: resourceManager.ResourceManager): Promise<Map<string, Any>> {
    const encoded: Uint8Array = await manager.getMediaByName('start_icon');
    const source = image.createImageSource(encoded.buffer.slice(encoded.byteOffset, encoded.byteOffset + encoded.byteLength));
    try {
      const map = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
      try {
        const size = (await map.getImageInfo()).size;
        const pixels = new ArrayBuffer(map.getPixelBytesNumber());
        if (size.width !== size.height || pixels.byteLength !== size.width * size.height * 4) return inactive();
        await map.readPixelsToBuffer(pixels);
        const background = (manager.getColorByNameSync('start_window_background') | 0xFF000000) >>> 0;
        const reply: Map<string, Any> = new Map<string, Any>();
        reply.set('active', true);
        reply.set('sdk', deviceInfo.sdkApiVersion);
        reply.set('systemSplash', false);
        reply.set('systemIcon', true);
        reply.set('iconPx', size.width);
        reply.set('icon', new Uint8Array(pixels));
        reply.set('background', background);
        reply.set('backgroundBottom', background);
        reply.set('dark', manager.getConfigurationSync().colorMode === resourceManager.ColorMode.DARK);
        reply.set('coldEngine', nativeHostState().phase !== 'running');
        reply.set('motionAfterReady', true);
        return reply;
      } finally { await map.release(); }
    } finally { await source.release(); }
  }

  private answer(result: MethodResult): void {
    const manager = this.manager;
    let answered = false;
    const reply = (value: Map<string, Any>): void => {
      if (answered) return;
      answered = true;
      result.success(value);
    };
    setTimeout((): void => reply(inactive()), this.wait);
    if (!manager) { reply(inactive()); return; }
    this.describe(manager).then(reply).catch((): void => reply(inactive()));
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    const mark: Any = call.method === 'mark' ? call.argument('name') : call.method;
    hilog.info(0x3F00, 'DshLaunch', '%{public}s', typeof mark === 'string' ? mark : call.method);
    switch (call.method) {
      case 'begin':
      case 'snapshot':
        this.answer(result);
        return;
      case 'reveal':
        result.success(false);
        return;
      case 'mark':
      case 'done':
        result.success(null);
        return;
      default: result.notImplemented();
    }
  }
}
