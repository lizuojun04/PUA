import 'dart:convert';
import 'dart:math' show min;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../plugins/islands/island_theme.dart' show cssColor;
import '../../theme/theme.dart';

abstract final class DshAppLimits {
  static const maxBytes = 128 * 1024;

  static const minHeight = 160.0;
  static const maxHeight = 480.0;

  static const placeholderHeight = 220.0;

  static const maxErrors = 5;
  static const maxErrorLength = 400;
}

bool dshAppTooLarge(String source) {
  if (source.length * 3 <= DshAppLimits.maxBytes) return false;
  if (source.length > DshAppLimits.maxBytes) return true;
  return utf8.encode(source).length > DshAppLimits.maxBytes;
}

int dshAppKilobytes(String source) => (utf8.encode(source).length + 1023) ~/ 1024;

int dshAppLines(String source) => source.isEmpty ? 0 : '\n'.allMatches(source.trimRight()).length + 1;

final _tags = RegExp(r'<[^<>]*>');
final _space = RegExp(r'\s+');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos|nbsp);');

const _titleWindow = 8 * 1024;

String? dshAppTitle(String source) {
  final html = source.length > _titleWindow ? source.substring(0, _titleWindow) : source;
  final lower = html.toLowerCase();
  final title = _element(html, lower, 'title');
  if (title != null) return title;
  var i = 0;
  while (true) {
    final lt = lower.indexOf('<', i);
    if (lt < 0) return null;
    final raw = _rawText.where((tag) => _opens(lower, lt, tag)).firstOrNull;
    if (raw != null) {
      final close = lower.indexOf('</$raw', lt + 1);
      if (close < 0) return null;
      i = close + 2;
      continue;
    }
    final level = lt + 2 < lower.length ? lower[lt + 2] : '';
    if (lower.startsWith('<h', lt) && '123'.contains(level) && level.isNotEmpty && _opens(lower, lt, 'h$level')) {
      final text = _element(html, lower, 'h$level', from: lt);
      if (text != null) return text;
      if (lower.indexOf('</h$level', lt) < 0) return null;
    }
    i = lt + 1;
  }
}

const _rawText = ['script', 'style', 'template'];

bool _opens(String lower, int at, String tag) {
  if (!lower.startsWith('<$tag', at)) return false;
  final next = at + tag.length + 1;
  if (next >= lower.length) return false;
  final c = lower.codeUnitAt(next);
  return c == 0x3E || c == 0x2F || c == 0x20 || (c >= 0x09 && c <= 0x0D);
}

String? _element(String html, String lower, String tag, {int from = 0}) {
  var at = lower.indexOf('<$tag', from);
  while (at >= 0 && !_opens(lower, at, tag)) {
    at = lower.indexOf('<$tag', at + 1);
  }
  if (at < 0) return null;
  final open = lower.indexOf('>', at);
  if (open < 0) return null;
  final close = lower.indexOf('</$tag', open);
  if (close < 0) return null;
  return _plain(html.substring(open + 1, min(close, open + 1 + 512)));
}

String? _plain(String? html) {
  if (html == null) return null;
  String char(int? code) => code != null && code > 0 && code <= 0x10FFFF ? String.fromCharCode(code) : ' ';
  final text = html.replaceAll(_tags, ' ').replaceAllMapped(_entity, (m) {
    final e = m.group(1)!;
    if (e.startsWith('#x')) return char(int.tryParse(e.substring(2), radix: 16));
    if (e.startsWith('#')) return char(int.tryParse(e.substring(1)));
    return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' '}[e]!;
  });
  final line = text.replaceAll(_space, ' ').trim();
  if (line.isEmpty) return null;
  return line.length <= 48 ? line : '${line.substring(0, 47)}…';
}

Uri dshAppOrigin(String source) =>
    Uri.parse('https://${sha1.convert(utf8.encode(source)).toString().substring(0, 16)}.app.pua.invalid/');

@immutable
class DshAppLook {
  const DshAppLook({required this.dark, required this.vars, this.textZoom = 100});

  factory DshAppLook.of(BuildContext context, {required Color background, required Color well}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    return DshAppLook(
      dark: dark,
      textZoom: MediaQuery.textScalerOf(context).scale(100).round().clamp(50, 300),
      vars: {
        '--dsh-bg': cssColor(background),
        '--dsh-surface': cssColor(well),
        '--dsh-text': cssColor(scheme.onSurface),
        '--dsh-text-2': cssColor(scheme.onSurfaceVariant),
        '--dsh-text-3': cssColor(colors.textTertiary),
        '--dsh-accent': cssColor(scheme.primary),
        '--dsh-on-accent': cssColor(scheme.onPrimary),
        '--dsh-border': cssColor(scheme.onSurface.withValues(alpha: dark ? 0.14 : 0.12)),
        '--dsh-success': cssColor(colors.success),
        '--dsh-warning': cssColor(colors.warning),
        '--dsh-danger': cssColor(colors.danger),
      },
    );
  }

  final bool dark;
  final Map<String, String> vars;
  final int textZoom;

  @override
  bool operator ==(Object other) =>
      other is DshAppLook && other.dark == dark && other.textZoom == textZoom && _sameVars(other.vars, vars);

  static bool _sameVars(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  int get hashCode =>
      Object.hash(dark, textZoom, Object.hashAllUnordered(vars.entries.map((e) => Object.hash(e.key, e.value))));
}

const _font =
    'system-ui, -apple-system, "PingFang SC", "HarmonyOS Sans SC", "Noto Sans CJK SC", "Microsoft YaHei", sans-serif';
const _mono = 'ui-monospace, "JetBrains Mono", "SF Mono", Menlo, Consolas, monospace';

String dshAppBaseCss(DshAppLook look) {
  final vars = [for (final e in look.vars.entries) '${e.key}:${e.value};'].join();
  return ':root{$vars--dsh-radius:12px;--dsh-pad:16px;--dsh-font:$_font;--dsh-mono:$_mono}'
      ':where(:root){color-scheme:${look.dark ? 'dark' : 'light'};background:transparent;color:var(--dsh-text);'
      'font:15px/1.55 var(--dsh-font);-webkit-text-size-adjust:100%;-webkit-tap-highlight-color:transparent}'
      ':where(*,*::before,*::after){box-sizing:border-box}'
      ':where(body){margin:0;padding:var(--dsh-pad)}'
      ':where(h1,h2,h3,h4){margin:0 0 .5em;line-height:1.3;font-weight:600}'
      ':where(h1){font-size:1.3em}:where(h2){font-size:1.15em}:where(h3,h4){font-size:1em}'
      ':where(p,ul,ol){margin:0 0 .75em}'
      ':where(a){color:var(--dsh-accent)}'
      ':where(small){color:var(--dsh-text-2)}'
      ':where(button,input,select,textarea){font:inherit;color:inherit}'
      ':where(button){border:0;border-radius:999px;padding:.5em 1.1em;background:var(--dsh-accent);'
      'color:var(--dsh-on-accent);font-weight:500;touch-action:manipulation;transition:transform .09s,opacity .16s}'
      ':where(button:active){transform:scale(.97)}'
      ':where(button:disabled){opacity:.4}'
      ':where(input:not([type=range],[type=checkbox],[type=radio],[type=color]),select,textarea){'
      'border:1px solid var(--dsh-border);border-radius:10px;padding:.5em .75em;background:var(--dsh-surface);'
      'outline:none}'
      ':where(input,select,textarea):focus-visible{border-color:var(--dsh-accent)}'
      ':where(input[type=range],input[type=checkbox],input[type=radio],progress){accent-color:var(--dsh-accent)}'
      ':where(table){border-collapse:collapse}'
      ':where(th,td){padding:.4em .6em;border-bottom:1px solid var(--dsh-border);text-align:left}'
      ':where(hr){border:0;border-top:1px solid var(--dsh-border)}'
      ':where(code,pre,kbd){font-family:var(--dsh-mono);font-size:.9em}'
      ':where(img,svg,video){max-width:100%}';
}

const dshAppContentPolicy =
    "default-src https: data: blob: 'unsafe-inline' 'unsafe-eval'; "
    'connect-src https: wss: data: blob:; '
    "frame-src 'self' data: blob:; "
    "object-src 'none'; form-action 'none'";

final _viewportName = RegExp(r'''name\s*=\s*["']?viewport''');

bool _hasViewport(String source) {
  final lower = source.toLowerCase();
  var at = lower.indexOf('<meta');
  while (at >= 0) {
    final end = lower.indexOf('>', at);
    if (end < 0) return false;
    if (_viewportName.hasMatch(lower.substring(at, end))) return true;
    at = lower.indexOf('<meta', end);
  }
  return false;
}

String dshAppDocument(String source, {required DshAppLook look, required String nonce, bool hidden = false}) {
  final viewport = _hasViewport(source)
      ? ''
      : '<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">';
  return '<!doctype html><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="$dshAppContentPolicy">'
      '$viewport<style data-dsh-app>${dshAppBaseCss(look)}</style>'
      '<script>${_reporter(nonce)}${_quiet(hidden)}</script>'
      '$source';
}

String dshAppQuietScript(bool hidden) => 'window.__dshApp&&window.__dshApp.quiet($hidden);';

String dshAppRestyleScript(DshAppLook look) =>
    '(function(s){if(s)s.textContent=${jsonEncode(dshAppBaseCss(look))};})'
    '(document.querySelector("style[data-dsh-app]"));';

const _mark = '⁣dshapp:';

String _reporter(String nonce) =>
    '''
(function(){var K=${jsonEncode('$_mark$nonce:')},say=console.debug.bind(console),raf=requestAnimationFrame.bind(window);
function tell(k,v){try{say(K+k+":"+v)}catch(_){}}
var seen={},errors=0;
function fail(m){if(seen[m]||errors>=10)return;seen[m]=1;errors++;tell("e",m)}
var spent=0,since=0;
function room(){var now=Date.now();if(now-since>1000){since=now;spent=0}return ++spent<=40}
["log","info","warn","debug","error"].forEach(function(k){var f=console[k];if(f)console[k]=function(){if(room())return f.apply(console,arguments)}});
function str(v){try{return v&&v.message?String(v.message):String(v)}catch(_){return "?"}}
addEventListener("error",function(e){var t=e.target;
if(t&&t!==window&&(t.src||t.href)){fail("Failed to load "+String(t.tagName).toLowerCase()+" "+(t.src||t.href));return}
var m=e.message||str(e.error);if(e.lineno)m+=" (line "+e.lineno+")";fail(m);e.preventDefault()},true);
addEventListener("unhandledrejection",function(e){fail("Unhandled rejection: "+str(e.reason));e.preventDefault()});
window.open=function(){return null};
var last=-1,queued=false;
function measure(){var d=document.documentElement,b=document.body,h=d.getBoundingClientRect().height;
if(b){var s=getComputedStyle(b);h=Math.max(h,b.scrollHeight+(parseFloat(s.marginTop)||0)+(parseFloat(s.marginBottom)||0))}
return Math.ceil(h)}
function queue(){if(queued)return;queued=true;raf(function(){queued=false;var h=measure();
if(Math.abs(h-last)>=1){last=h;tell("h",h)}})}
function watch(){queue();if(window.ResizeObserver){var r=new ResizeObserver(queue);r.observe(document.documentElement);
if(document.body)r.observe(document.body)}if(document.fonts&&document.fonts.ready)document.fonts.ready.then(queue)}
if(document.readyState==="loading")addEventListener("DOMContentLoaded",watch);else watch();
addEventListener("resize",queue);
addEventListener("load",function(){queue();raf(function(){raf(function(){tell("p",1)})})});
})();''';

String _quiet(bool hidden) =>
    '''
(function(W,D){var Q=$hidden,N=1,T={},F={},M=[],sT=W.setTimeout,cT=W.clearTimeout,sI=W.setInterval,cI=W.clearInterval,
rA=W.requestAnimationFrame,cA=W.cancelAnimationFrame,P=Object.getOwnPropertyDescriptor(Document.prototype,"hidden");
function real(){try{return!!(P&&P.get&&P.get.call(D))}catch(_){return false}}
function hid(){return Q||real()}
function code(f){return typeof f==="function"?f:function(){(0,eval)(String(f))}}
function rest(a){return Array.prototype.slice.call(a,2)}
function fire(id,t){if(T[id]!==t)return;if(Q){t.d=1;return}t.d=0;if(t.i)t.at=Date.now();else delete T[id];t.f.apply(W,t.a)}
function later(id,t){sT.call(W,function(){fire(id,t)},0)}
function arm(id,t){t.n=sI.call(W,function(){fire(id,t)},t.ms)}
W.setTimeout=function(f,ms){var id=N++,t={f:code(f),a:rest(arguments)};T[id]=t;t.n=sT.call(W,function(){fire(id,t)},ms);return id};
W.setInterval=function(f,ms){var id=N++,t={f:code(f),a:rest(arguments),ms:Math.max(+ms||0,0),i:1,at:Date.now()};T[id]=t;
if(!Q)arm(id,t);return id};
W.clearTimeout=W.clearInterval=function(id){var t=T[id];if(!t)return;delete T[id];if(t.n!=null)(t.i?cI:cT).call(W,t.n)};
function frame(id,f){f.n=rA.call(W,function(ts){if(F[id]!==f)return;if(Q){f.n=null;return}delete F[id];f.cb(ts)})}
W.requestAnimationFrame=function(cb){var id=N++,f={cb:cb};F[id]=f;if(!Q)frame(id,f);return id};
W.cancelAnimationFrame=function(id){var f=F[id];if(!f)return;delete F[id];if(f.n!=null)cA.call(W,f.n)};
try{Object.defineProperty(D,"hidden",{configurable:true,get:hid});
Object.defineProperty(D,"visibilityState",{configurable:true,get:function(){return hid()?"hidden":"visible"}})}catch(_){}
function changed(){var e;try{e=new Event("visibilitychange",{bubbles:true})}catch(_){e=D.createEvent("Event");
e.initEvent("visibilitychange",true,false)}D.dispatchEvent(e)}
function media(q){var i,m;if(q){M=[];m=D.querySelectorAll("audio,video");for(i=0;i<m.length;i++)if(!m[i].paused){m[i].pause();M.push(m[i])}}
else{for(i=0;i<M.length;i++){try{var p=M[i].play();if(p&&p.catch)p.catch(function(){})}catch(_){}}M=[]}}
function quiet(q){q=!!q;if(q===Q)return;var was=hid(),now=Date.now(),id,t;Q=q;
for(id in T){t=T[id];if(t.i){if(q){if(t.n!=null)cI.call(W,t.n);t.n=null}else{arm(id,t);if(now-t.at>=t.ms)later(id,t)}}
else if(!q&&t.d)later(id,t)}
if(!q)for(id in F)if(F[id].n==null)frame(id,F[id]);
try{media(q)}catch(_){}if(hid()!==was)changed()}
Object.defineProperty(W,"__dshApp",{value:{quiet:quiet}});
})(window,document);''';

sealed class DshAppSignal {
  const DshAppSignal();
}

final class DshAppHeight extends DshAppSignal {
  const DshAppHeight(this.height);
  final double height;
}

final class DshAppPainted extends DshAppSignal {
  const DshAppPainted();
}

final class DshAppError extends DshAppSignal {
  const DshAppError(this.message);
  final String message;
}

final class DshAppStale extends DshAppSignal {
  const DshAppStale();
}

DshAppSignal? dshAppSignal(String message, String nonce) {
  if (!message.startsWith(_mark)) return null;
  final body = message.substring(_mark.length);
  final prefix = '$nonce:';
  if (!body.startsWith(prefix) || body.length < prefix.length + 2) return const DshAppStale();
  final value = body.substring(prefix.length + 2);
  return switch (body[prefix.length]) {
    'h' => switch (double.tryParse(value)) {
      final h? when h.isFinite && h >= 0 => DshAppHeight(h),
      _ => const DshAppStale(),
    },
    'p' => const DshAppPainted(),
    'e' => DshAppError(value),
    _ => const DshAppStale(),
  };
}

bool dshAppIgnoredConsole(String message) => message.startsWith('Failed to load resource');

String dshAppErrorText(String message) {
  final line = message.trim();
  return line.length <= DshAppLimits.maxErrorLength ? line : '${line.substring(0, DshAppLimits.maxErrorLength)}…';
}

enum DshAppNavigation {
  stay,

  external,

  block,
}

DshAppNavigation dshAppNavigation(Uri origin, String url, {bool isMainFrame = true}) {
  if (!isMainFrame) return DshAppNavigation.stay;
  final target = Uri.tryParse(url);
  if (target == null) return DshAppNavigation.block;
  if (target.scheme == origin.scheme && target.host == origin.host) {
    final own = (target.path == origin.path || target.path.isEmpty) && !target.hasQuery;
    return own ? DshAppNavigation.stay : DshAppNavigation.block;
  }
  return target.scheme == 'https' && target.userInfo.isEmpty && dshAppPublicHost(target.host)
      ? DshAppNavigation.external
      : DshAppNavigation.block;
}

bool dshAppLeftOrigin(Uri origin, String url) {
  final target = Uri.tryParse(url);
  if (target == null || (target.scheme != 'http' && target.scheme != 'https')) return false;
  return target.scheme != origin.scheme || target.host != origin.host;
}

bool dshAppPublicHost(String host) {
  var h = host.toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.isEmpty || (!h.contains('.') && !h.contains(':'))) return false;
  if (h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.endsWith('.invalid')) return false;
  final v4 = h.split('.').map(int.tryParse).toList();
  if (v4.length == 4 && v4.every((p) => p != null && p >= 0 && p <= 255)) {
    final [a, b, ..._] = v4.cast<int>();
    return !(a == 0 ||
        a == 10 ||
        a == 127 ||
        (a == 100 && b >= 64 && b <= 127) ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        a >= 224);
  }
  if (h.contains(':')) {
    final bare = h.replaceAll('[', '').replaceAll(']', '');
    return !(bare == '::1' ||
        bare == '::' ||
        bare.startsWith('fc') ||
        bare.startsWith('fd') ||
        bare.startsWith('fe8') ||
        bare.startsWith('fe9') ||
        bare.startsWith('fea') ||
        bare.startsWith('feb') ||
        bare.startsWith('::ffff:'));
  }
  return true;
}
