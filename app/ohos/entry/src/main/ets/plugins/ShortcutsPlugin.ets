import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';
import {
  Any, FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel, MethodResult
} from '@ohos/flutter_ohos';

export default class ShortcutsPlugin implements FlutterPlugin, MethodCallHandler {
  private static pending: Map<string, Any>[] = [];
  private static receiver?: ShortcutsPlugin;
  private channel?: MethodChannel;
  private ready: boolean = false;

  getUniqueClassName(): string { return 'DshShortcutsPlugin'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    ShortcutsPlugin.receiver = this;
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'dsh/shortcuts');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.ready = false;
    if (ShortcutsPlugin.receiver === this) ShortcutsPlugin.receiver = undefined;
    this.channel?.setMethodCallHandler(null);
    this.channel = undefined;
  }

  static receive(want: Want, launch: AbilityConstant.LaunchParam): boolean {
    const kind: Any = want.parameters?.['dshShortcut'];
    if (kind !== 'new' && kind !== 'voice') return false;
    const event: Map<string, Any> = new Map<string, Any>();
    event.set('kind', launch.launchReasonMessage === 'ReasonMessage_DesktopShortcut' ? kind : 'new');
    ShortcutsPlugin.pending.push(event);
    ShortcutsPlugin.flush();
    return true;
  }

  private static flush(): void {
    const receiver = ShortcutsPlugin.receiver;
    if (!receiver?.ready || !receiver.channel) return;
    while (ShortcutsPlugin.pending.length > 0) {
      receiver.channel.invokeMethod('entry', ShortcutsPlugin.pending.shift()!);
    }
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'ready':
        this.ready = true;
        result.success(true);
        ShortcutsPlugin.flush();
        return;
      case 'setRecent':
        result.success(true);
        return;
      default: result.notImplemented();
    }
  }
}
