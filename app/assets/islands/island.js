(function () {
  if (window.__dshGoIsland) return;

  var CHANNEL = 'DshGoIsland';
  var MARK = 'data-pua-island';
  var FORM = 'data-pua-island-form';

  var st = {
    cfg: null,
    phase: 'idle',
    slotEl: null,
    frame: null,
    marked: [],
    baseline: null,
    theme: null,
    insets: { top: 0, bottom: 0 },
    lastSize: -1,
    lastHit: '',
    hitTimer: 0,
    hitAt: 0,
    hitWindowTimer: 0,
    hitWindowUntil: 0,
    sizeQueued: false,
    reapplyQueued: false,
    darkGuard: 0,
    touchedAt: 0,
  };

  var t0 = Date.now();
  var trace = [];
  function step(name) {
    if (trace.length < 40) trace.push((Date.now() - t0) + ' ' + name);
  }

  var terminal = null;

  function post(msg) {
    if (st.leaving) return;
    if (msg && (msg.t === 'ready' || msg.t === 'empty' || msg.t === 'error')) terminal = msg;
    if (msg && msg.t !== 'size' && msg.t !== 'hit') {
      step('post ' + msg.t + (msg.code ? ' ' + msg.code : '') + (msg.detail ? ' ' + String(msg.detail).slice(0, 80) : ''));
    }
    if (msg && st.cfg && st.cfg.load != null) msg.load = st.cfg.load;
    try {
      if (window[CHANNEL]) window[CHANNEL].postMessage(JSON.stringify(msg));
    } catch (e) {}
  }

  function sleep(ms) {
    return new Promise(function (r) { setTimeout(r, ms); });
  }

  function nextFrame(fn) {
    var done = false;
    var run = function () { if (!done) { done = true; fn(); } };
    requestAnimationFrame(run);
    setTimeout(run, 50);
  }

  function waitFor(find, ms) {
    var until = Date.now() + (ms || 8000);
    return new Promise(function (resolve) {
      (function tick() {
        var el = null;
        try { el = find(); } catch (e) {}
        if (el) return resolve(el);
        if (Date.now() > until) return resolve(null);
        setTimeout(tick, 120);
      })();
    });
  }

  function text(el) {
    return (el.textContent || '').replace(/\s+/g, ' ').trim();
  }

  function namesOf(n) {
    var names = [n.getAttribute('aria-label') || '', text(n)];
    var leaves = n.querySelectorAll('*');
    for (var l = 0; l < leaves.length; l++) {
      if (!leaves[l].children.length) names.push(text(leaves[l]));
    }
    return names;
  }

  function byName(root, selector, labels) {
    if (!root || !labels || !labels.length) return null;
    var nodes = root.querySelectorAll(selector);
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      var names = namesOf(n);
      for (var j = 0; j < labels.length; j++) {
        for (var k = 0; k < names.length; k++) {
          var name = names[k];
          if (name === labels[j] || name.indexOf(labels[j] + ' ') === 0) return n;
        }
      }
    }
    return null;
  }

  function allByExactName(root, selector, labels) {
    var hits = [];
    if (!root || !labels || !labels.length) return hits;
    var nodes = root.querySelectorAll(selector);
    for (var i = 0; i < nodes.length; i++) {
      var names = namesOf(nodes[i]);
      for (var k = 0; k < names.length; k++) {
        if (labels.indexOf(names[k]) >= 0) {
          hits.push(nodes[i]);
          break;
        }
      }
    }
    return hits.filter(function (n) {
      return !hits.some(function (o) { return o !== n && within(o, n); });
    });
  }

  function within(el, ancestor) {
    for (var p = el.parentElement; p; p = p.parentElement) {
      if (p === ancestor) return true;
    }
    return false;
  }

  async function onlyByName(root, selector, names, ms) {
    var found = await waitFor(function () {
      var hits = allByExactName(typeof root === 'function' ? root() : root, selector, names);
      return hits.length ? hits : null;
    }, ms);
    if (!found) return null;
    return found.length > 1 ? 'two' : found[0];
  }

  function namedElsewhere(slot, names) {
    var bridge = window.__dshGoBridge;
    var cell = st.cfg && st.cfg.cell;
    if (!bridge || !bridge.occupants || !cell) return false;
    try {
      return bridge.occupants(slot).some(function (o) {
        return o && o.cell !== cell && typeof o.label === 'string' &&
          names.indexOf(o.label.replace(/\s+/g, ' ').trim()) >= 0;
      });
    } catch (e) {
      return false;
    }
  }

  function isCurrent(el) {
    var v = el.getAttribute('aria-current');
    return v !== null && v !== 'false';
  }

  function drawnIn(slot) {
    var slotEl = findSlot(slot);
    return slotEl ? firstBoxChild(slotEl) : null;
  }

  function hit(what, how) {
    step(what + ' ' + how);
    return true;
  }

  function miss(what, why) {
    step(what + ' miss: ' + why);
    return false;
  }

  function cssEscape(v) {
    return window.CSS && CSS.escape ? CSS.escape(v) : String(v).replace(/["\\]/g, '\\$&');
  }

  function release() {
    try { return (window.__DSH_BOOT__ && window.__DSH_BOOT__.release && window.__DSH_BOOT__.release.version) || null; } catch (e) { return null; }
  }


  function addMark(el, word) {
    var v = el.getAttribute(MARK) || '';
    var words = v ? v.split(' ') : [];
    if (words.indexOf(word) < 0) {
      words.push(word);
      el.setAttribute(MARK, words.join(' '));
      st.marked.push(el);
    }
  }

  function clearMarks() {
    var html = document.documentElement;
    var all = document.querySelectorAll('[' + MARK + ']');
    for (var i = 0; i < all.length; i++) {
      if (all[i] !== html) all[i].removeAttribute(MARK);
    }
    st.marked = [];
  }


  function rendered(el, depth) {
    if (!el || depth > 4) return false;
    for (var c = el.firstElementChild; c; c = c.nextElementSibling) {
      if (getComputedStyle(c).display === 'contents') {
        if (rendered(c, depth + 1)) return true;
      } else {
        var r = c.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) return true;
      }
    }
    return false;
  }

  function entries(el) {
    var n = 0;
    for (var c = el.firstElementChild; c; c = c.nextElementSibling) n++;
    return n;
  }

  function outlets(slot) {
    return Array.prototype.slice.call(document.querySelectorAll('[data-slot="' + cssEscape(slot) + '"]'));
  }

  function findSlot(slot) {
    var all = outlets(slot);
    var keyedCordis = slot === 'tool.view.cordis' && document.querySelector('[data-cordis-business-view]');
    for (var i = 0; i < all.length; i++) {
      if (keyedCordis) {
        var business = all[i].closest('[data-cordis-business-view]');
        if (!business || business.getAttribute('data-cordis-business-view') !== st.cfg.cell) continue;
      }
      if (ownTab(all[i], slot) && rendered(all[i], 0)) return all[i];
    }
    return null;
  }

  var RIGHT_TAB = 'data-sidebar-right-tab';

  function ownTab(outlet, slot) {
    if (slot === 'settings.plugins.tab' && st.settingsPanel) {
      var panel = document.getElementById(st.settingsPanel);
      return !!panel && !panel.hasAttribute('hidden') && panel.contains(outlet);
    }
    if (slot !== 'sidebar.right.pane.tab' || !st.tabShown || !document.querySelector('[' + RIGHT_TAB + ']')) return true;
    for (var p = outlet.parentElement; p; p = p.parentElement) {
      var id = p.getAttribute && p.getAttribute(RIGHT_TAB);
      if (id !== null && id !== undefined) return id === st.tabShown;
    }
    return false;
  }

  function slotsOf(cfg) {
    return cfg && cfg.slots && cfg.slots.length ? cfg.slots : [cfg.slot];
  }

  function findSlots(cfg) {
    var found = [];
    var keys = slotsOf(cfg);
    for (var i = 0; i < keys.length; i++) {
      var el = findSlot(keys[i]);
      if (el) found.push(el);
    }
    return found;
  }

  function findAny(cfg) {
    return findSlots(cfg)[0] || null;
  }

  function commonFrame(els) {
    var chain = [];
    for (var p = els[0]; p && p !== document.body; p = p.parentElement) chain.push(p);
    var at = 0;
    for (var i = 1; i < els.length; i++) {
      var hit = -1;
      for (var q = els[i]; q && q !== document.body && hit < 0; q = q.parentElement) hit = chain.indexOf(q);
      if (hit < 0) return null;
      at = Math.max(at, hit);
    }
    var frame = chain[at];
    while (frame && frame !== document.body && getComputedStyle(frame).display === 'contents') frame = frame.parentElement;
    return frame && frame !== document.body ? frame : null;
  }

  function scrollable(el) {
    var cs = getComputedStyle(el);
    return /(auto|scroll|overlay)/.test(cs.overflowY) && el.clientHeight > 0;
  }

  function boxParent(el) {
    var p = el.parentElement;
    while (p && p !== document.body && getComputedStyle(p).display === 'contents') p = p.parentElement;
    return p;
  }

  function firstBoxChild(el) {
    for (var c = el.firstElementChild; c; c = c.nextElementSibling) {
      if (getComputedStyle(c).display === 'contents') {
        var inner = firstBoxChild(c);
        if (inner) return inner;
      } else {
        return c;
      }
    }
    return null;
  }

  function frameFor(slotEl, stretch) {
    if (stretch === 'none') return null;
    if (stretch === 'child') return firstBoxChild(slotEl);
    if (stretch === 'parent') return boxParent(slotEl);
    for (var p = slotEl.parentElement; p && p !== document.body; p = p.parentElement) {
      if (scrollable(p)) return p;
    }
    return boxParent(slotEl);
  }

  function mark(slotEl, frame) {
    clearMarks();
    addMark(slotEl, 'shown');
    if (!frame) return;
    addMark(frame, 'frame');
    if (!slotEl.contains(frame)) addMark(frame, 'block');
    if (frame.contains(slotEl) && frame !== slotEl) {
      var path = [];
      for (var p = slotEl; p && p !== frame; p = p.parentElement) path.push(p);
      for (var i = 0; i < path.length; i++) {
        var node = path[i];
        var parent = node.parentElement;
        if (node !== slotEl) addMark(node, 'path');
        for (var s = parent.firstElementChild; s; s = s.nextElementSibling) {
          if (s !== node && s.tagName !== 'STYLE' && s.tagName !== 'SCRIPT') addMark(s, 'off');
        }
      }
    }
    for (var a = frame.parentElement; a && a !== document.documentElement; a = a.parentElement) {
      var cs = getComputedStyle(a);
      if (cs.transform !== 'none' || cs.filter !== 'none' || cs.contain !== 'none' ||
          cs.perspective !== 'none' || cs.willChange !== 'auto' ||
          (cs.backdropFilter && cs.backdropFilter !== 'none')) {
        addMark(a, 'chain');
      }
    }
  }

  function markMany(slotEls, frame) {
    clearMarks();
    var path = [];
    for (var i = 0; i < slotEls.length; i++) {
      addMark(slotEls[i], 'shown');
      for (var p = slotEls[i]; p && p !== frame; p = p.parentElement) {
        if (path.indexOf(p) < 0) path.push(p);
      }
    }
    addMark(frame, 'frame');
    addMark(frame, 'block');
    for (var j = 0; j < path.length; j++) {
      var node = path[j];
      if (slotEls.indexOf(node) < 0) addMark(node, 'path');
      var parent = node.parentElement;
      for (var s = parent.firstElementChild; s; s = s.nextElementSibling) {
        if (path.indexOf(s) < 0 && s.tagName !== 'STYLE' && s.tagName !== 'SCRIPT') addMark(s, 'off');
      }
    }
    for (var a = frame.parentElement; a && a !== document.documentElement; a = a.parentElement) {
      var cs = getComputedStyle(a);
      if (cs.transform !== 'none' || cs.filter !== 'none' || cs.contain !== 'none' ||
          cs.perspective !== 'none' || cs.willChange !== 'auto' ||
          (cs.backdropFilter && cs.backdropFilter !== 'none')) {
        addMark(a, 'chain');
      }
    }
  }

  function apply() {
    var cfg = st.cfg;
    var frame;
    if (cfg.stretch === 'common') {
      var all = findSlots(cfg);
      if (!all.length) return false;
      frame = all.length === 1 ? boxParent(all[0]) : commonFrame(all);
      if (!frame) return false;
      st.slotEls = all;
      st.slotEl = all[0];
      st.frame = frame;
      markMany(all, frame);
      uninert();
      frame.style.setProperty('--pua-island-pad-x', (cfg.pad && cfg.pad[0] != null ? cfg.pad[0] : 16) + 'px');
      frame.style.setProperty('--pua-island-pad-y', (cfg.pad && cfg.pad[1] != null ? cfg.pad[1] : 16) + 'px');
      return true;
    }
    var slotEl = findSlot(cfg.slot);
    if (!slotEl) return false;
    frame = frameFor(slotEl, cfg.stretch || 'scroller');
    st.slotEl = slotEl;
    st.slotEls = [slotEl];
    st.frame = frame;
    mark(slotEl, frame);
    uninert();
    if (frame) {
      frame.style.setProperty('--pua-island-pad-x', (cfg.pad && cfg.pad[0] != null ? cfg.pad[0] : 16) + 'px');
      frame.style.setProperty('--pua-island-pad-y', (cfg.pad && cfg.pad[1] != null ? cfg.pad[1] : 16) + 'px');
    }
    return true;
  }

  function scheduleReapply() {
    if (st.reapplyQueued || st.phase !== 'ready') return;
    st.reapplyQueued = true;
    nextFrame(function () {
      st.reapplyQueued = false;
      if (st.phase !== 'ready') return;
      var ok = st.slotEl && st.slotEl.isConnected && (!st.frame || st.frame.isConnected) &&
        st.slotEl.getAttribute(MARK) && rendered(st.slotEl, 0);
      if (ok && st.cfg.stretch === 'common') {
        var now = findSlots(st.cfg);
        ok = now.length === st.slotEls.length && now.every(function (el, i) { return el === st.slotEls[i]; });
      }
      if (!ok && !apply()) {
        st.phase = 'failed';
        post({ t: 'empty', slot: st.cfg.slot, code: 'slot-missing', detail: 'gone' });
        return;
      }
      if (st.frame && !st.frame.getAttribute(MARK)) apply();
      markLayers();
      measure();
    });
  }

  var LAYER_WINDOW = 3000;

  function layerRoots() {
    var roots = document.body ? [document.body] : [];
    if (st.cfg && st.cfg.mode !== 'overlay') {
      var overlays = outlets('shell.overlay');
      for (var i = 0; i < overlays.length; i++) roots.push(overlays[i]);
    }
    return roots;
  }

  function snapshotLayers() {
    var nodes = [];
    var roots = layerRoots();
    for (var i = 0; i < roots.length; i++) {
      for (var c = roots[i].firstElementChild; c; c = c.nextElementSibling) nodes.push(c);
    }
    return nodes;
  }

  function markLayers() {
    if (!st.baseline) return;
    var fresh = Date.now() - st.touchedAt <= LAYER_WINDOW;
    var roots = layerRoots();
    for (var i = 0; i < roots.length; i++) {
      for (var c = roots[i].firstElementChild; c; c = c.nextElementSibling) {
        if (st.baseline.indexOf(c) >= 0 || c.tagName === 'SCRIPT' || c.tagName === 'STYLE') continue;
        if (fresh) {
          if (!c.getAttribute(MARK)) addMark(c, 'layer');
        } else {
          st.baseline.push(c);
        }
      }
    }
  }

  function uninert() {
    var keep = st.frame || st.slotEl;
    if (!keep) return;
    for (var e = keep; e && e !== document.documentElement; e = e.parentElement) {
      if (e.hasAttribute && e.hasAttribute('inert')) {
        e.removeAttribute('inert');
        st.uninerted = (st.uninerted || 0) + 1;
      }
    }
  }

  function inertAbove(el) {
    for (var e = el; e && e !== document.documentElement; e = e.parentElement) {
      if (e.hasAttribute && e.hasAttribute('inert')) return true;
    }
    return false;
  }

  function inIsland(el) {
    return !!(el && el.closest && el.closest('[' + MARK + '~="frame"],[' + MARK + '~="shown"],[' + MARK + '~="layer"]'));
  }

  ['pointerdown', 'keydown', 'focusin'].forEach(function (type) {
    document.addEventListener(type, function (e) {
      if (st.phase === 'ready' && inIsland(e.target)) {
        st.touchedAt = Date.now();
        bumpHitWindow(LAYER_WINDOW);
      }
    }, true);
  });


  function contentHeight() {
    var frame = st.frame;
    if (!frame) return 0;
    var top = frame.getBoundingClientRect().top;
    var bottom = 0;
    for (var c = frame.firstElementChild; c; c = c.nextElementSibling) {
      if (getComputedStyle(c).display === 'none') continue;
      var r = c.getBoundingClientRect();
      if (r.height > 0) bottom = Math.max(bottom, r.bottom);
    }
    var shown = st.slotEls || (st.slotEl ? [st.slotEl] : []);
    for (var s = 0; s < shown.length; s++) {
      var kids = shown[s].querySelectorAll(':scope > *');
      for (var i = 0; i < kids.length; i++) {
        var rr = kids[i].getBoundingClientRect();
        if (rr.height > 0) bottom = Math.max(bottom, rr.bottom);
      }
    }
    var pad = parseFloat(getComputedStyle(frame).paddingBottom) || 0;
    return Math.max(0, Math.ceil(bottom - top + frame.scrollTop + pad));
  }

  function measure() {
    if (st.phase !== 'ready' || !st.cfg || st.cfg.mode !== 'panel' || st.sizeQueued) return;
    st.sizeQueued = true;
    nextFrame(function () {
      st.sizeQueued = false;
      var h = contentHeight();
      if (Math.abs(h - st.lastSize) >= 1) {
        st.lastSize = h;
        post({ t: 'size', h: h });
      }
    });
  }

  var MAX_RECTS = 16;

  function collectRects(el, depth, out) {
    if (!el || depth > 5) return;
    for (var c = el.firstElementChild; c; c = c.nextElementSibling) rectsOf(c, depth, out);
  }

  function rectsOf(c, depth, out) {
    var cs = getComputedStyle(c);
    if (cs.display === 'contents') return collectRects(c, depth + 1, out);
    if (cs.display === 'none' || cs.visibility === 'hidden') return;
    var r = c.getBoundingClientRect();
    if (r.width <= 0 || r.height <= 0) return;
    if (cs.pointerEvents === 'none' || r.width * r.height > window.innerWidth * window.innerHeight * 0.8) {
      return collectRects(c, depth + 1, out);
    }
    out.push([Math.round(r.left), Math.round(r.top), Math.ceil(r.width), Math.ceil(r.height)]);
  }

  function mergeRects(rects) {
    while (rects.length > MAX_RECTS) {
      var best = null;
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          var a = rects[i], b = rects[j];
          var x = Math.min(a[0], b[0]), y = Math.min(a[1], b[1]);
          var w = Math.max(a[0] + a[2], b[0] + b[2]) - x, h = Math.max(a[1] + a[3], b[1] + b[3]) - y;
          var grow = w * h - a[2] * a[3] - b[2] * b[3];
          if (!best || grow < best.grow) best = { i: i, j: j, r: [x, y, w, h], grow: grow };
        }
      }
      rects.splice(best.j, 1);
      rects[best.i] = best.r;
    }
    return rects;
  }

  function reportHits() {
    if (st.phase !== 'ready' || !st.cfg || st.cfg.mode !== 'overlay') return;
    var now = Date.now();
    var wait = 100 - (now - st.hitAt);
    if (wait > 0) {
      if (!st.hitTimer) st.hitTimer = setTimeout(function () { st.hitTimer = 0; reportHits(); }, wait);
      return;
    }
    st.hitAt = now;
    var rects = [];
    if (st.slotEl) collectRects(st.slotEl, 0, rects);
    var layers = document.querySelectorAll('[' + MARK + '~="layer"]');
    for (var i = 0; i < layers.length; i++) rectsOf(layers[i], 0, rects);
    rects = mergeRects(rects);
    var key = JSON.stringify(rects);
    if (key === st.lastHit) return;
    st.lastHit = key;
    post({ t: 'hit', rects: rects, dpr: window.devicePixelRatio || 1 });
  }

  function bumpHitWindow(ms) {
    if (st.phase !== 'ready' || !st.cfg || st.cfg.mode !== 'overlay') return;
    var until = Date.now() + (ms || LAYER_WINDOW);
    if (until > st.hitWindowUntil) st.hitWindowUntil = until;
    if (!st.hitWindowTimer) {
      st.hitWindowTimer = setInterval(function () {
        if (st.phase !== 'ready' || Date.now() > st.hitWindowUntil) {
          clearInterval(st.hitWindowTimer);
          st.hitWindowTimer = 0;
          return;
        }
        reportHits();
      }, 250);
    }
  }


  function themeStyle() {
    var s = document.getElementById('pua-island-theme');
    if (!s) {
      s = document.createElement('style');
      s.id = 'pua-island-theme';
      document.head.appendChild(s);
    }
    return s;
  }

  function applyTheme(theme) {
    if (!theme) return;
    st.theme = theme;
    st.darkGuard = 0;
    var tokens = theme.tokens || {};
    var decl = [];
    Object.keys(tokens).forEach(function (k) {
      if (/^--[a-z0-9-]+$/.test(k) && /^[#a-z0-9(),.\s%-]+$/i.test(String(tokens[k]))) {
        decl.push(k + ':' + tokens[k] + '!important');
      }
    });
    var scheme = theme.dark ? 'dark' : 'light';
    themeStyle().textContent =
      'html[data-pua-island]{color-scheme:' + scheme + '!important}' +
      'html[data-pua-island] body,html[data-pua-island] body[data-ds-dark-theme]{' + decl.join(';') + '}';
    enforceScheme();
  }

  function enforceScheme() {
    if (!st.theme || !document.body) return;
    var want = !!st.theme.dark;
    if (document.body.hasAttribute('data-ds-dark-theme') !== want) {
      if (st.darkGuard++ > 20) return;
      document.body.toggleAttribute('data-ds-dark-theme', want);
    }
  }

  function applyInsets(insets) {
    st.insets = insets || st.insets;
    var root = document.documentElement.style;
    root.setProperty('--pua-island-top', Math.max(0, +st.insets.top || 0) + 'px');
    root.setProperty('--pua-island-bottom', Math.max(0, +st.insets.bottom || 0) + 'px');
  }

  function installCss(css) {
    if (!css) return;
    var s = document.getElementById('pua-island-css');
    if (!s) {
      s = document.createElement('style');
      s.id = 'pua-island-css';
      document.head.appendChild(s);
    }
    s.textContent = css;
  }


  var labels = {};

  function sidebar() {
    return document.querySelector('[data-slot="sidebar"]');
  }

  function main() {
    return document.querySelector('[data-slot="main"]');
  }

  async function openSettingsSection(names) {
    var bridge = window.__dshGoBridge;
    var cfg = st.cfg || {};
    if (bridge && bridge.occupants) {
      try {
        var own = bridge.occupants('settings.section').filter(function (o) {
          return o.cell === cfg.cell && (!cfg.package || o.package === cfg.package) &&
            o.active !== false && !o.masked && typeof o.label === 'string' && o.label.trim();
        });
        if (own.length === 1) names = [own[0].label.replace(/\s+/g, ' ').trim()];
      } catch (e) {}
    }
    if (namedElsewhere('settings.section', names)) return miss('section', 'another section by its name');
    var dialog = await waitFor(function () { return document.querySelector('[data-shortcut-modal="settings"]'); }, 2000);
    if (!dialog) return miss('section', 'no settings');
    var nav = await onlyByName(dialog, 'nav button', names, 1500);
    if (nav === 'two') return miss('section', 'two by its name');
    if (!nav) return miss('section', 'none by its name');
    return pressUntilCurrent('section', nav, function () { return allByExactName(dialog, 'nav button', names); }, 'settings.section');
  }

  async function pressUntilCurrent(what, control, again, slot) {
    var before = drawnIn(slot);
    if (isCurrent(control) && before) return hit(what, 'already current');
    control.click();
    var ok = await waitFor(function () {
      var now = again();
      var drawn = drawnIn(slot);
      return now.length === 1 && isCurrent(now[0]) && drawn && drawn !== before ? true : null;
    }, 2500);
    return ok ? hit(what, 'current') : miss(what, 'not current after the click');
  }

  async function openSettingsPlugin(cell) {
    var dialog = await waitFor(function () { return document.querySelector('[data-shortcut-modal="settings"]'); }, 2000);
    if (!dialog) return miss('settings-plugin', 'no settings');
    var tabs = function () {
      return Array.prototype.filter.call(dialog.querySelectorAll('button[role="tab"]'), function (el) {
        return (el.getAttribute('aria-controls') || '').endsWith('-panel-' + cell);
      });
    };
    var tab = await waitFor(function () { return tabs()[0]; }, 1500);
    if (!tab) {
      var occupants = window.__dshGoBridge.occupants('settings.plugins.tab');
      return occupants.length === 1 && occupants[0].cell === cell && !!findSlot('settings.plugins.tab');
    }
    if (tabs().length !== 1) return miss('settings-plugin', 'ambiguous tab');
    if (tab.getAttribute('aria-selected') !== 'true') tab.click();
    var ok = await waitFor(function () {
      var current = tabs();
      if (current.length !== 1 || current[0].getAttribute('aria-selected') !== 'true') return null;
      var id = current[0].getAttribute('aria-controls');
      var panel = document.getElementById(id);
      if (!panel || panel.getAttribute('role') !== 'tabpanel' || panel.hasAttribute('hidden')) return null;
      st.settingsPanel = id;
      return findSlot('settings.plugins.tab');
    }, 2500);
    return ok ? hit('settings-plugin', 'selected') : miss('settings-plugin', 'not selected');
  }

  async function openPlugin(pkg, row) {
    var sel = 'li[data-plugin-package="' + cssEscape(pkg) + '"]';
    var detail = '[data-plugin-detail="' + cssEscape(pkg) + '"]';
    var card = await waitFor(function () {
      var root = main();
      if (!root) return null;
      if (root.querySelector(detail)) return root.querySelector(detail);
      var c = root.querySelector(sel);
      if (c) return c;
      var back = byName(root, 'button', labels.pluginsBack);
      if (back) back.click();
      var more = byName(root, 'button', labels.more);
      if (more) more.click();
      return null;
    }, 3500);
    if (!card) return false;
    if (!card.matches(detail)) {
      var open = card.querySelector('button[aria-label]') || card.querySelector('button');
      if (!open) return false;
      open.click();
      if (!(await waitFor(function () { return document.querySelector(detail); }, 3000))) return false;
    }
    if (!row) return true;
    var rowEl = await waitFor(function () {
      return document.querySelector(detail + ' [data-plugin-row="' + cssEscape(row) + '"]');
    }, 3000);
    if (!rowEl) return false;
    var hit = rowEl.matches('button,a') ? rowEl : (rowEl.querySelector('button,a') || rowEl);
    hit.click();
    return true;
  }

  async function openPanel(names) {
    if (namedElsewhere('sidebar.panellist', names)) return miss('panel', 'another panel by its name');
    var row = await onlyByName(sidebar, 'nav button', names, 8000);
    if (row === 'two') return miss('panel', 'two by its name');
    if (!row) return miss('panel', 'none by its name');
    return pressUntilCurrent('panel', row, function () { return allByExactName(sidebar(), 'nav button', names); }, 'main');
  }

  async function openRightbarTab(names) {
    var bridge = window.__dshGoBridge;
    var cell = st.cfg && st.cfg.cell;
    if (bridge && bridge.openTab) {
      if (!cell) return miss('tab', 'no id');
      var result = null;
      try {
        result = await bridge.openTab(cell, { timeoutMs: 6000 });
      } catch (e) {}
      step('bridge openTab ' + (result && (result.ok ? 'ok' : result.reason)));
      if (!(result && result.ok)) return miss('tab', 'the bridge could not open it by its id');
      var shown = activeTab();
      st.tabShown = typeof result.tabId === 'string' ? result.tabId : shown ? shown.id : null;
      return hit('tab', 'opened by id');
    }
    if (namedElsewhere('sidebar.right.pane.tab', names)) return miss('tab', 'another tab by its name');
    var rightbar = function () { return document.querySelector('[data-slot="rightbar"]'); };
    var way = await waitFor(function () {
      if (allByExactName(rightbar(), 'button', names).length) return { entry: true };
      var control = byName(document, 'button', labels.openRightbar) || byName(rightbar(), 'button', labels.newTab);
      return control ? { control: control } : null;
    }, 8000);
    if (!way) return miss('tab', 'no way in');
    if (way.control) way.control.click();
    var entry = await onlyByName(rightbar, 'button', names, 4000);
    if (entry === 'two') return miss('tab', 'two by its name');
    if (!entry) return miss('tab', 'none by its name');
    var kind = entry.getAttribute('data-sidebar-right-guide-entry');
    if (!kind) return miss('tab', 'an entry without its kind');
    entry.click();
    var opened = await waitFor(function () {
      var tab = activeTab();
      return tab && tab.kind === kind ? tab : null;
    }, 3000);
    if (!opened) return miss('tab', 'not recorded as the active tab');
    st.tabShown = opened.id;
    return hit('tab', kind + ' is the active tab');
  }

  var PANE_STORE = 'dsh.sidebar-right.v1.';

  function activeTab() {
    var session = st.cfg && st.cfg.target && st.cfg.target.session;
    if (!session) return null;
    try {
      var saved = JSON.parse(localStorage.getItem(PANE_STORE + session) || 'null');
      var surface = saved && saved.bySession && saved.bySession[session];
      var layout = surface && surface.layout;
      var pane = layout && layout.nodes && layout.nodes[layout.activePaneId];
      var tab = pane && pane.activeTabId && layout.tabs && layout.tabs[pane.activeTabId];
      return tab && typeof tab.kind === 'string' ? { id: String(pane.activeTabId), kind: tab.kind } : null;
    } catch (e) {
      return null;
    }
  }

  async function openView(view) {
    var id = view && typeof view.id === 'string' ? view.id : '';
    var names = (view && view.names) || [];
    if (!id || !names.length) return false;
    var row = await waitFor(function () { return document.querySelector('[data-conversation-tabs]'); }, 4000);
    if (!row) return false;
    keepViewPreference();
    var current = function () {
      var slotEl = findSlot('conversation.view');
      return slotEl ? firstBoxChild(slotEl) : null;
    };
    var named = function () { return allByExactName(row, 'button[role="tab"]', names); };
    var selected = function () {
      var all = row.querySelectorAll('button[role="tab"]');
      for (var i = 0; i < all.length; i++) {
        if (all[i].getAttribute('aria-selected') === 'true') return all[i];
      }
      return null;
    };
    var before = current();
    var storedBefore = storedView();
    var tabs = named();
    if (tabs.length > 1) return viewMiss('two tabs by its name');
    var tab = tabs[0] || null;
    var on = selected();
    if (storedBefore === id && before && (tab ? on === tab : !on)) return viewOpen(id, 'already');
    if (tab && on === tab) return viewMiss('selected tab stored as ' + storedBefore);
    if (tab) {
      tab.click();
    } else {
      var more = byName(document, 'button', labels.moreViews);
      if (!more) return viewMiss('no tab');
      more.click();
      var items = await waitFor(function () {
        var menus = document.querySelectorAll('[role="menu"]');
        var hits = [];
        for (var i = 0; i < menus.length; i++) {
          hits = hits.concat(allByExactName(menus[i], '[role^="menuitem"], button, li', names));
        }
        return hits.length ? hits : null;
      }, 2000);
      if (!items) return viewMiss('no row');
      if (items.length > 1) return viewMiss('two rows by its name');
      items[0].click();
    }
    step('view clicked');
    var verdict = await waitFor(function () {
      var stored = storedView();
      if (stored !== undefined && stored !== storedBefore && stored !== id) return 'stored as ' + stored;
      if (stored !== id) return null;
      var now = current();
      if (!now || now === before) return null;
      var shown = selected();
      if (!shown) return 'ok';
      var mine = named();
      return mine.length === 1 && mine[0] === shown ? 'ok' : null;
    }, 2500);
    if (verdict !== 'ok') return viewMiss(verdict || 'unconfirmed');
    return viewOpen(id, 'confirmed');
  }

  function viewOpen(id, how) {
    st.viewShown = id;
    step('view ' + how + ' ' + id);
    return true;
  }

  function viewMiss(why) {
    step('view miss: ' + why);
    return false;
  }

  var VIEW_STORE = 'dsh.conversation.';

  function storedView() {
    var session = st.cfg && st.cfg.target && st.cfg.target.session;
    if (!session) return undefined;
    try {
      var stored = JSON.parse(localStorage.getItem(VIEW_STORE + session) || 'null');
      return stored && typeof stored === 'object' && typeof stored.view === 'string' ? stored.view : null;
    } catch (e) {
      return undefined;
    }
  }

  function keepViewPreference() {
    var session = st.cfg && st.cfg.target && st.cfg.target.session;
    if (!session || st.viewPref) return;
    try {
      var key = VIEW_STORE + session;
      var stored = JSON.parse(localStorage.getItem(key) || 'null');
      var view = stored && typeof stored === 'object' && typeof stored.view === 'string' ? stored.view : null;
      st.viewPref = { key: key, view: view };
    } catch (e) {}
  }

  function restoreViewPreference() {
    var kept = st.viewPref;
    if (!kept) return;
    try {
      var stored = JSON.parse(localStorage.getItem(kept.key) || 'null');
      if (!stored || typeof stored !== 'object' || stored.view === kept.view) return;
      if (st.viewShown && stored.view !== st.viewShown) return;
      stored.view = kept.view;
      localStorage.setItem(kept.key, JSON.stringify(stored));
      step('view preference kept');
    } catch (e) {}
  }

  var HOP = 'pua-island-hop';

  function storedSession() {
    try {
      return (JSON.parse(localStorage.getItem('dsh.sessions.current') || '{}') || {}).sessionId || null;
    } catch (e) {
      return null;
    }
  }

  function hopTo(sessionId, hopId) {
    try {
      localStorage.setItem('dsh.sessions.current', JSON.stringify({ sessionId: sessionId }));
      sessionStorage.setItem(HOP, hopId);
    } catch (e) {
      return false;
    }
    step('hop');
    st.leaving = true;
    var url = new URL(location.href);
    url.searchParams.set('pua-hop', String(Date.now()));
    location.replace(url.toString());
    return true;
  }

  async function navigate(target, attempt) {
    target = target || {};
    step('navigate#' + attempt + ' ' + JSON.stringify(target).slice(0, 120));
    var web = target.web ? Object.assign({}, target.web) : null;
    var hopId = (st.cfg && st.cfg.slot) + '|' + (target.session || '');
    var hopped = false;
    try {
      hopped = sessionStorage.getItem(HOP) === hopId;
      if (hopped) sessionStorage.removeItem(HOP);
    } catch (e) {}
    if (hopped) st.hopsSeen = true;
    if (window.__dshAppOpening) {
      try { await window.__dshAppOpening; } catch (e) {}
    }
    if (target.session) {
      if (storedSession() !== target.session && !st.hopsSeen) {
        if (hopTo(target.session, hopId)) return 'hop';
      }
      var shown = await waitFor(function () {
        return document.querySelector('[data-slot="conversation.session"]');
      }, attempt === 0 ? 6000 : 2000);
      step('conversation ' + (shown ? 'on screen' : 'missing'));
      if (!shown && !st.hopsSeen && hopTo(target.session, hopId)) return 'hop';
    }
    if (web && Object.keys(web).length && window.__dshAppOpen) {
      window.__dshAppOpen(web);
      try {
        if ((await window.__dshAppOpening) !== true) return false;
      } catch (e) { return false; }
    }
    step('web done');
    var then = target.then;
    if (!then) return true;
    if (then.sidebar) return !!(await waitFor(function () { return findSlot('sidebar.footer.action'); }, 2500));
    if (then.settingsPlugin) return openSettingsPlugin(then.settingsPlugin);
    if (then.settings) return openSettingsSection(then.settings);
    if (then.plugin) return openPlugin(then.plugin, then.row || null);
    if (then.panel) return openPanel(then.panel);
    if (then.rightbar) return openRightbarTab(then.rightbar);
    if (then.view) return openView(then.view);
    return true;
  }


  function capped(promise, ms) {
    return Promise.race([Promise.resolve(promise), sleep(ms)]);
  }

  async function probe(cfg) {
    var bridge = await waitFor(function () { return window.__dshGoBridge; }, 8000);
    if (bridge && bridge.report) {
      step('report');
      try { await capped(bridge.report(), 4000); } catch (e) {}
    } else {
      step(window.__DSH_BOOT__ ? 'no bridge api' : 'no boot graph');
    }
    st.phase = 'ready';
    post({ t: 'ready', slot: cfg.slot, release: release(), found: 0, probe: true, detail: bridge ? 'reported' : 'no bridge' });
  }

  function thirdPartyAll(cfg) {
    var keys = slotsOf(cfg);
    var n = 0;
    for (var i = 0; i < keys.length; i++) {
      var c = thirdParty(keys[i]);
      if (c < 0) return c;
      n += c;
    }
    return n;
  }

  function thirdParty(slot) {
    var bridge = window.__dshGoBridge;
    if (!bridge || !bridge.occupants) return -1;
    try {
      return bridge.occupants(slot).filter(function (o) { return !o.masked && !o.official; }).length;
    } catch (e) {
      return -1;
    }
  }



  var observing = false;
  var SESSION_KEY = 'dsh.sessions.current';

  function checkSession() {
    var now = storedSession();
    if (now && now !== st.selection) post({ t: 'session', id: now });
    st.selection = now;
  }

  function watchSessionStorage() {
    st.selection = storedSession();
    var proto = typeof Storage !== 'undefined' && Storage.prototype;
    if (proto && !proto.__dshIslandSessionHook) {
      proto.__dshIslandSessionHook = true;
      ['setItem', 'removeItem', 'clear'].forEach(function (name) {
        var original = proto[name];
        if (typeof original !== 'function') return;
        proto[name] = function (key) {
          var result = original.apply(this, arguments);
          try {
            if (typeof localStorage !== 'undefined' && this === localStorage && (key === SESSION_KEY || name === 'clear')) {
              checkSession();
            }
          } catch (e) {}
          return result;
        };
      });
    } else if (typeof localStorage !== 'undefined' && localStorage && !localStorage.__dshIslandSessionHook) {
      localStorage.__dshIslandSessionHook = true;
      ['setItem', 'removeItem', 'clear'].forEach(function (name) {
        var original = localStorage[name];
        if (typeof original !== 'function') return;
        localStorage[name] = function (key) {
          var result = original.apply(this, arguments);
          if (key === SESSION_KEY || name === 'clear') checkSession();
          return result;
        };
      });
    }
    window.addEventListener('storage', function (e) {
      if (!e || e.key === null || e.key === SESSION_KEY) checkSession();
    });
  }

  function isAncestorOf(node, target) {
    for (var p = target; p; p = p.parentElement) {
      if (p === node) return true;
    }
    return false;
  }

  function inKnownIsland(node) {
    var el = node && node.nodeType === 1 ? node : node && node.parentElement;
    if (!el) return false;
    if (st.frame && st.frame.contains(el)) return true;
    var slots = st.slotEls || (st.slotEl ? [st.slotEl] : []);
    for (var i = 0; i < slots.length; i++) {
      if (slots[i] && slots[i].contains(el)) return true;
    }
    return !!(el.closest && el.closest('[' + MARK + '~="layer"]'));
  }

  function isPortalRoot(node) {
    if (!node || node.nodeType !== 1) return false;
    if (node === document.body) return true;
    return !!(st.cfg && st.cfg.mode !== 'overlay' && node.getAttribute && node.getAttribute('data-slot') === 'shell.overlay');
  }

  function isWatchedSlotMutation(node) {
    if (!st.cfg || st.cfg.stretch !== 'common') return false;
    var el = node && node.nodeType === 1 ? node : node && node.parentElement;
    var slotEl = el && el.closest ? el.closest('[data-slot]') : null;
    return !!(slotEl && slotsOf(st.cfg).indexOf(slotEl.getAttribute('data-slot')) >= 0);
  }

  function observe() {
    if (observing) return;
    observing = true;
    new MutationObserver(function (records) {
      var needReapply = false;
      var needMeasure = false;
      var needHits = false;
      var keep = st.frame || st.slotEl;
      for (var i = 0; i < records.length; i++) {
        var r = records[i];
        var t = r.target;
        if (r.type === 'attributes') {
          if (t === document.body && r.attributeName === 'data-ds-dark-theme') {
            enforceScheme();
            continue;
          }
          if (r.attributeName === 'inert') {
            if (st.phase === 'ready' && keep && isAncestorOf(t, keep)) uninert();
            continue;
          }
          if (inKnownIsland(t)) {
            needMeasure = true;
            needHits = true;
            if (t === st.frame || t === st.slotEl) needReapply = true;
          }
          continue;
        }
        if (isPortalRoot(t)) {
          needReapply = true;
          needHits = true;
          continue;
        }
        if (inKnownIsland(t) || isWatchedSlotMutation(t)) {
          needReapply = true;
          needMeasure = true;
          needHits = true;
          continue;
        }
        if (keep && (!keep.isConnected || (st.slotEl && !st.slotEl.isConnected))) {
          needReapply = true;
          needMeasure = true;
          needHits = true;
        }
      }
      if (needReapply) scheduleReapply();
      if (needMeasure) measure();
      if (needHits) {
        reportHits();
        bumpHitWindow(600);
      }
    }).observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['data-ds-dark-theme', 'class', 'style', 'aria-expanded', 'data-state', 'inert'] });
    if (window.ResizeObserver) {
      var ro = new ResizeObserver(function () { measure(); reportHits(); });
      ro.observe(document.documentElement);
      st.resizeObserver = ro;
    }
    window.addEventListener('resize', function () { measure(); reportHits(); });
    document.addEventListener('scroll', function () { reportHits(); }, true);
    ['pointerup', 'pointercancel'].forEach(function (type) {
      document.addEventListener(type, function () { reportHits(); bumpHitWindow(600); }, true);
    });
    document.addEventListener('pointermove', function () {
      if (Date.now() - st.touchedAt <= LAYER_WINDOW) reportHits();
    }, true);
    ['transitionrun', 'animationstart'].forEach(function (type) {
      document.addEventListener(type, function (e) {
        if (st.phase === 'ready' && inIsland(e.target)) {
          reportHits();
          bumpHitWindow(LAYER_WINDOW);
        }
      }, true);
    });
    ['transitionend', 'transitioncancel', 'animationend', 'animationcancel'].forEach(function (type) {
      document.addEventListener(type, function (e) {
        if (st.phase === 'ready' && inIsland(e.target)) reportHits();
      }, true);
    });
    watchSessionStorage();
  }



  function watchContent() {
    if (!st.resizeObserver) return;
    try {
      if (st.frame) st.resizeObserver.observe(st.frame);
      var shown = st.slotEls || (st.slotEl ? [st.slotEl] : []);
      for (var s = 0; s < shown.length; s++) {
        var kids = shown[s].querySelectorAll(':scope > *');
        for (var i = 0; i < kids.length; i++) st.resizeObserver.observe(kids[i]);
      }
    } catch (e) {}
  }

  document.addEventListener('click', function (e) {
    if (st.phase !== 'ready') return;
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a) return;
    var url;
    try { url = new URL(a.getAttribute('href'), location.href); } catch (err) { return; }
    if (url.origin === location.origin) return;
    e.preventDefault();
    e.stopPropagation();
    if (url.protocol === 'https:') post({ t: 'link', url: url.href });
  }, true);

  async function init(cfg) {
    if (!cfg || typeof cfg.slot !== 'string') return;
    if (st.cfg && st.phase !== 'failed') {
      st.cfg.load = cfg.load;
      if (terminal) {
        var again = Object.assign({}, terminal);
        delete again.load;
        post(again);
      }
      if (st.phase === 'ready') {
        st.lastSize = -1;
        measure();
        st.lastHit = '';
        reportHits();
      }
      return;
    }
    st.cfg = cfg;
    st.phase = 'opening';
    if (!document.head || !document.body) {
      await waitFor(function () { return document.head && document.body; }, 5000);
      if (!document.head || !document.body) return;
    }
    labels = cfg.labels || {};
    var html = document.documentElement;
    html.setAttribute(MARK, '');
    html.setAttribute(FORM, cfg.mode || 'page');
    installCss(cfg.css);
    applyTheme(cfg.theme);
    applyInsets(cfg.insets);
    if (cfg.mode === 'probe') return probe(cfg);

    step('init ' + cfg.slot);
    var boot = await waitFor(sidebar, cfg.bootMs || 15000);
    step(boot ? 'booted' : 'no boot');
    if (!boot) {
      st.phase = 'failed';
      return post({ t: 'error', slot: cfg.slot, code: 'boot', detail: 'no client' });
    }
    var filtered = cfg.mode === 'overlay' || ['sidebar.footer.action', 'settings.plugins.tab', 'plugins.detail.section'].indexOf(cfg.slot) >= 0;
    if (filtered) {
      var bridge = await waitFor(function () { return window.__dshGoBridge; }, 2500);
      var allowed = false;
      try {
        allowed = !!(cfg.package && typeof cfg.cell === 'string' && bridge && bridge.filter && bridge.occupants &&
          bridge.filter(cfg.slot, [{ package: cfg.package, cell: cfg.cell }]) === true);
      } catch (e) {}
      if (!allowed) {
        st.phase = 'failed';
        return post({ t: 'error', slot: cfg.slot, code: 'filter-unavailable', detail: 'package isolation unavailable' });
      }
    }
    if (!filtered && cfg.mask && window.__dshGoBridge && window.__dshGoBridge.mask) {
      try { window.__dshGoBridge.mask(slotsOf(cfg)); } catch (e) {}
    }
    var opened = true;
    var outlet = null;
    for (var attempt = 0; attempt < 3 && !outlet; attempt++) {
      try { opened = await navigate(cfg.target, attempt); } catch (e) { opened = false; }
      if (opened === 'hop') return;
      if (cfg.target && (cfg.target.web || cfg.target.then)) await sleep(cfg.settleMs || 150);
      st.phase = 'waiting';
      step('opened ' + opened);
      outlet = await waitFor(function () { return findAny(cfg); }, attempt < 2 ? 1500 : (cfg.slotMs || 3000));
      if (opened !== true) outlet = null;
    }
    if (!outlet) {
      st.phase = 'failed';
      restoreViewPreference();
      var exists = slotsOf(cfg).some(function (k) { return outlets(k).length > 0; });
      return post({
        t: 'empty',
        slot: cfg.slot,
        code: exists ? 'empty' : 'slot-missing',
        detail: opened ? '' : 'navigation',
      });
    }
    if (filtered) {
      var selected = window.__dshGoBridge.occupants(cfg.slot).some(function (o) {
        return o.package === cfg.package && o.cell === cfg.cell && o.active && !o.masked;
      });
      if (!selected) {
        st.phase = 'failed';
        return post({ t: 'empty', slot: cfg.slot, code: 'empty', detail: 'selected entry not active' });
      }
    }
    if (cfg.mask && thirdPartyAll(cfg) === 0) {
      st.phase = 'failed';
      return post({ t: 'empty', slot: cfg.slot, code: 'empty', detail: 'only official entries' });
    }
    if (inertAbove(outlet)) {
      var collapse = byName(sidebar(), 'button', labels.closeSidebar);
      if (collapse) {
        step('collapse sidebar');
        collapse.click();
        await sleep(300);
        outlet = findAny(cfg) || outlet;
      }
    }
    st.baseline = snapshotLayers();
    apply();
    st.phase = 'ready';
    observe();
    watchContent();
    var found = 0;
    for (var f = 0; f < (st.slotEls || [outlet]).length; f++) found += entries((st.slotEls || [outlet])[f]);
    post({ t: 'ready', slot: cfg.slot, cell: st.viewShown || cfg.cell || null, release: release(), found: found });
    measure();
    reportHits();
    bumpHitWindow(600);
    if (st.viewPref) {
      restoreViewPreference();
      setTimeout(restoreViewPreference, 1500);
    }
  }

  window.addEventListener('pagehide', function () {
    st.leaving = true;
    if (st.hitTimer) { clearTimeout(st.hitTimer); st.hitTimer = 0; }
    if (st.hitWindowTimer) { clearInterval(st.hitWindowTimer); st.hitWindowTimer = 0; }
    restoreViewPreference();
  });

  window.__dshGoIsland = {
    init: function (cfg) {
      init(cfg).catch(function (e) {
        st.phase = 'failed';
        post({ t: 'error', slot: (cfg && cfg.slot) || '', code: 'crash', detail: String(e && e.message || e).slice(0, 200) });
      });
    },
    setTheme: applyTheme,
    setInsets: applyInsets,
    inspect: function () {
      var keep = '[' + MARK + '~="frame"],[' + MARK + '~="shown"],[' + MARK + '~="layer"]';
      var leaks = [];
      var all = document.body ? document.body.querySelectorAll('*') : [];
      for (var i = 0; i < all.length; i++) {
        var e = all[i];
        if (e.closest(keep) || getComputedStyle(e).visibility !== 'visible') continue;
        var r = e.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) leaks.push(e.tagName + '.' + String(e.className).slice(0, 40));
      }
      return {
        phase: st.phase,
        slot: st.cfg && st.cfg.slot,
        frame: st.frame ? st.frame.tagName + '.' + String(st.frame.className) : null,
        marks: st.marked.length,
        size: st.lastSize,
        hit: st.lastHit,
        nodes: all.length,
        leaks: leaks.length,
        leaked: leaks.slice(0, 5),
        trace: trace,
      };
    },
  };
})();
