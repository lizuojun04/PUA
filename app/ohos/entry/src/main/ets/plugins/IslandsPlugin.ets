import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import appManager from '@ohos.app.ability.appManager';
import EnvironmentCallback from '@ohos.app.ability.EnvironmentCallback';
import hidebug from '@ohos.hidebug';
import {
  Any, FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel, MethodResult
} from '@ohos/flutter_ohos';
import { systemMemoryBytes } from './OhosDeviceFacts';

const WEBVIEW_PLUGIN: string = 'WebViewFlutterPlugin';

function trimLevel(level: AbilityConstant.MemoryLevel): number | null {
  switch (level) {
    case AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW: return 10;
    case AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL: return 15;
    case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_MODERATE: return 40;
    case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_LOW: return 60;
    case AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL: return 80;
    default: return null;
  }
}

export default class IslandsPlugin implements FlutterPlugin, MethodCallHandler {
  private binding: FlutterPluginBinding | null = null;
  private methods: MethodChannel | null = null;
  private memoryWatch: number | null = null;

  getUniqueClassName(): string { return 'DshIslandsPlugin'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.binding = binding;
    this.methods = new MethodChannel(binding.getBinaryMessenger(), 'dsh/islands');
    this.methods.setMethodCallHandler(this);
    const watcher: EnvironmentCallback = {
      onConfigurationUpdated: (): void => {},
      onMemoryLevel: (level: AbilityConstant.MemoryLevel): void => {
        const trim = trimLevel(level);
        if (trim === null) return;
        const args: Map<string, Any> = new Map<string, Any>();
        args.set('level', trim);
        this.methods?.invokeMethod('trimMemory', args);
      }
    };
    try {
      this.memoryWatch = binding.getApplicationContext().getApplicationContext().on('environment', watcher);
    } catch (_) {  }
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    try {
      if (this.memoryWatch !== null) binding.getApplicationContext().getApplicationContext().off('environment', this.memoryWatch);
    } catch (_) {}
    this.memoryWatch = null;
    this.methods?.setMethodCallHandler(null);
    this.methods = null;
    this.binding = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'device':
        this.device().then((facts: Map<string, Any>): void => result.success(facts));
        return;
      case 'appPss':
        this.appPss(result);
        return;
      case 'attach':
        result.success(this.attach(call));
        return;
      case 'setDark':
        this.onWebView(call, result, (view: Any): void => view.setDarkMode(call.argument('dark') === true));
        return;
      case 'setTextZoom':
        this.onWebView(call, result, (view: Any): void => this.setTextZoom(view, call.argument('zoom')));
        return;
      case 'pause':
        this.onWebView(call, result, (view: Any): void => view.onInactive());
        return;
      case 'resume':
        this.onWebView(call, result, (view: Any): void => view.onActive());
        return;
      case 'destroy':
        this.onWebView(call, result, (view: Any): void => {
          view.setOnRenderExitedCallback(undefined);
          view.dispose();
        });
        return;
      default:
        result.notImplemented();
    }
  }

  private webView(call: MethodCall): Any {
    const id: Any = call.argument('id');
    if (typeof id !== 'number' || !Number.isSafeInteger(id)) return null;
    const registry = this.binding?.getFlutterEngine().getPlugins();
    if (!registry || !registry.has(WEBVIEW_PLUGIN)) return null;
    const plugin: Any = registry.get(WEBVIEW_PLUGIN);
    return plugin.getInstanceManager()?.getInstance(id) ?? null;
  }

  private onWebView(call: MethodCall, result: MethodResult, action: (view: Any) => void): void {
    const view: Any = this.webView(call);
    try {
      if (view !== null) action(view);
    } catch (_) {}
    result.success(null);
  }

  private attach(call: MethodCall): boolean {
    const view: Any = this.webView(call);
    if (view === null) return false;
    const id: number = call.argument('id');
    try {
      view.setDarkMode(call.argument('dark') === true);
      this.setTextZoom(view, call.argument('textZoom'));
      view.setOnRenderExitedCallback((crashed: boolean): void => {
        const args: Map<string, Any> = new Map<string, Any>();
        args.set('id', id);
        args.set('crashed', crashed);
        this.methods?.invokeMethod('rendererGone', args);
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  private setTextZoom(view: Any, percent: Any): void {
    if (typeof percent === 'number') view.getWebSettings().setTextZoom(Math.min(300, Math.max(50, Math.round(percent))));
  }

  private async device(): Promise<Map<string, Any>> {
    const facts: Map<string, Any> = new Map<string, Any>();
    const total = systemMemoryBytes();
    if (total !== null) {
      facts.set('totalMem', total);
      try {
        facts.set('availMem', Number(hidebug.getSystemMemInfo().availableMem) * 1024);
      } catch (_) {}
    }
    try {
      facts.set('lowRam', await appManager.isRamConstrainedDevice());
    } catch (_) {}
    return facts;
  }

  private appPss(result: MethodResult): void {
    const fail = (): void => result.error('ohos_islands_memory', 'App memory is unavailable.', null);
    try {
      hidebug.getAppNativeMemInfoAsync().then((info: hidebug.NativeMemInfo): void => result.success(Number(info.pss)), fail);
    } catch (_) {
      fail();
    }
  }
}
