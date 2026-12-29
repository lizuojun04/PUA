(function () {
  if (window.__dshAppOpen) return;

  var PENDING = 'dsh-app-open-pending';
  var STORE = 'dsh.sessions.current';
  var HOP_PARAM = 'pua-hop';
  var BLANK_SETTLE_MS = 1500;
  var STEPS_MS = 15000;
  var CARD_MARKS = ['data-plugin-package', 'data-plugin-item'];
  var CARD_OPEN = 'button[aria-label^="查看 "], button[aria-label^="View "]';
  var PLUGINS_CRUMB = '[data-plugin-panel] button[class*="_crumb"]';
  var LABELS = {
    panel: {
      plugins: ['插件', 'Plugins'],
      schedules: ['自动化任务', 'Automation tasks'],
    },
    settings: {
      general: ['通用设置', 'General'],
      models: ['模型', 'Models'],
      plugins: ['内置插件', 'Built-in plugins'],
      'agent-presets': ['Agent 预设', 'Agent presets'],
      account: ['账号与余额', 'Account'],
    },
    settingsButton: ['设置', 'Settings'],
    accountMenu: ['账号菜单', 'Account menu'],
    more: ['更多', 'More'],
    openRightbar: ['打开右侧边栏', 'Open right sidebar'],
    newTab: ['新标签页', 'New tab'],
    pluginsBack: ['返回插件', 'Back to plugins'],
    pluginsTab: {
      installed: ['已安装', 'Installed'],
      connectors: ['连接器', 'Connectors'],
    },
    files: ['工作区文件', 'Workspace files'],
    terminal: ['新建终端', 'New terminal'],
    openSidebar: ['打开侧边栏', 'Open sidebar'],
    cordis: ['Cordis 插件', 'Cordis plugins'],
    newSession: ['新会话', '新对话', 'New session', 'New chat'],
  };

  function report(ok, step) {
    try {
      if (window.DshAppOpen) window.DshAppOpen.postMessage(JSON.stringify({ ok: ok, step: step || null }));
    } catch (e) {}
  }

  function sleep(ms) {
    return new Promise(function (r) { setTimeout(r, ms); });
  }

  var current = null;

  function live(r) {
    return !r || (!r.stopped && Date.now() <= r.until);
  }

  function waitFor(find, ms, r) {
    var until = Date.now() + (ms || 8000);
    if (r && r.until < until) until = r.until;
    return new Promise(function (resolve) {
      (function tick() {
        if (r && r.stopped) return resolve(null);
        var el = null;
        try { el = find(); } catch (e) {}
        if (el) return resolve(el);
        if (Date.now() > until) return resolve(null);
        setTimeout(tick, 120);
      })();
    });
  }

  function press(r, el) {
    if (!el || !live(r)) return false;
    el.click();
    return true;
  }

  function takeOver(e) {
    if (current && current.booted && e && e.isTrusted) current.stopped = true;
  }
  document.addEventListener('pointerdown', takeOver, true);
  document.addEventListener('keydown', takeOver, true);

  function text(el) {
    return (el.textContent || '').replace(/\s+/g, ' ').trim();
  }

  function byName(root, selector, labels) {
    if (!root) return null;
    var nodes = root.querySelectorAll(selector);
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      var names = [n.getAttribute('aria-label') || '', text(n)];
      var leaves = n.querySelectorAll('*');
      for (var l = 0; l < leaves.length; l++) {
        if (!leaves[l].children.length) names.push(text(leaves[l]));
      }
      for (var j = 0; j < labels.length; j++) {
        for (var k = 0; k < names.length; k++) {
          var name = names[k];
          if (name === labels[j] || name.indexOf(labels[j] + ' ') === 0) return n;
        }
      }
    }
    return null;
  }

  function sidebar() {
    return document.querySelector('[data-slot="sidebar"]');
  }

  function storedSession() {
    try {
      return (JSON.parse(localStorage.getItem(STORE) || '{}') || {}).sessionId || null;
    } catch (e) {
      return null;
    }
  }

  async function openPanel(r, key) {
    var labels = LABELS.panel[key];
    return press(r, await waitFor(function () { return byName(sidebar(), 'button', labels); }, 8000, r));
  }

  async function openCordis(r) {
    var find = function () {
      return document.querySelector('[data-cordis-badge]') || byName(document, 'button', LABELS.cordis);
    };
    if (!(await waitFor(find, 8000, r))) return false;
    await sleep(400);
    if (!live(r)) return false;
    if (window.__dshApp && window.__dshApp.sidebarOpen && !window.__dshApp.sidebarOpen()) {
      window.__dshApp.toggleSidebar();
      await sleep(400);
    }
    var badge = find();
    if (!badge || !live(r)) return false;
    if (badge.getAttribute('aria-expanded') !== 'true') press(r, badge);
    return !!(await waitFor(function () { return document.querySelector('[data-cordis-panel]'); }, 3000, r));
  }

  function settingsDialog() {
    return document.querySelector('[data-shortcut-modal="settings"]');
  }

  function settingsButtons(key, fallback, pkg) {
    var dialog = settingsDialog();
    if (!dialog) return [];
    var names = labelsOf(fallback && fallback.length ? fallback : LABELS.settings[key]);
    var bridge = window.__dshGoBridge;
    if (bridge && bridge.occupants) {
      try {
        var entries = bridge.occupants('settings.section').filter(function (o) { return o.active !== false; });
        var own = entries.filter(function (o) { return o.cell === key; });
        if (own.length > 1) return [];
        if (pkg && own.length === 1 && own[0].package && own[0].package !== pkg) return [];
        if (own.length === 1 && (!pkg || own[0].package === pkg) && labelsOf([own[0].label]).length) names = labelsOf([own[0].label]);
        if (entries.some(function (o) { return o.cell !== key && names.indexOf(labelsOf([o.label])[0]) >= 0; })) return [];
      } catch (e) {}
    }
    return Array.prototype.filter.call(dialog.querySelectorAll('nav button'), function (button) {
      var label = button.lastElementChild || button;
      return names.indexOf(button.getAttribute('aria-label') || text(label)) >= 0;
    });
  }

  function currentSetting(button) {
    var value = button.getAttribute('aria-current');
    return value !== null && value !== 'false';
  }

  async function openSettings(r, key, names, pkg) {
    var way = await waitFor(function () {
      if (settingsDialog()) return { opened: true };
      var direct = byName(sidebar(), 'button', LABELS.settingsButton);
      if (direct) return { button: direct };
      var account = byName(document, 'button', LABELS.accountMenu);
      return account ? { button: account, menu: true } : null;
    }, 8000, r);
    if (!way) return false;
    if (!way.opened) {
      if (!press(r, way.button)) return false;
      if (way.menu) {
        var item = await waitFor(function () {
          return byName(document, '[role="menuitem"]', LABELS.settingsButton);
        }, 3000, r);
        if (!press(r, item)) return false;
      }
    }
    if (!(await waitFor(settingsDialog, 4000, r))) return false;
    if (key === true) return true;
    var buttons = await waitFor(function () {
      var matches = settingsButtons(key, names, pkg);
      return matches.length ? matches : null;
    }, 3000, r);
    if (!buttons || buttons.length !== 1) return false;
    if (currentSetting(buttons[0])) return live(r);
    if (!press(r, buttons[0])) return false;
    return !!(await waitFor(function () {
      var matches = settingsButtons(key, names, pkg);
      return matches.length === 1 && currentSetting(matches[0]);
    }, 3000, r));
  }

  function pluginCard(root, labels, names) {
    if (!root) return null;
    var marked = root.querySelectorAll('[data-plugin-package], [data-plugin-item]');
    for (var i = 0; i < labels.length; i++) {
      for (var m = 0; m < marked.length; m++) {
        for (var a = 0; a < CARD_MARKS.length; a++) {
          if (marked[m].getAttribute(CARD_MARKS[a]) !== labels[i]) continue;
          var open = marked[m].querySelector(CARD_OPEN);
          if (open) return open;
        }
      }
    }
    return byName(root, 'button', names);
  }

  async function openPluginItem(r, labels) {
    if (!(await openPanel(r, 'plugins'))) return false;
    var main = function () { return document.querySelector('[data-slot="main"]'); };
    var names = [];
    labels.forEach(function (l) { names.push(l, '查看 ' + l, 'View ' + l); });
    var backs = 0;
    var pressedAt = 0;
    var rendered = await waitFor(function () {
      var root = main();
      if (!root) return null;
      var cards = root.querySelector(CARD_OPEN);
      if (cards) return cards;
      if (backs < 3 && Date.now() - pressedAt > 600) {
        var list = pluginsTabList();
        var installed = list && pluginsTabIn(list, 'installed');
        var back = (installed && !selected(installed) && installed) ||
          byName(root, 'button', LABELS.pluginsBack) || root.querySelector(PLUGINS_CRUMB);
        if (press(r, back)) {
          backs++;
          pressedAt = Date.now();
        }
      }
      return null;
    }, 6000, r);
    if (!rendered) return false;
    var card = pluginCard(main(), labels, names);
    if (!card && press(r, byName(main(), 'button', LABELS.more))) {
      card = await waitFor(function () { return pluginCard(main(), labels, names); }, 2000, r);
    }
    return press(r, card);
  }

  function pluginsTabList() {
    return document.querySelector('[data-plugin-header-part="tabs"] [role="tablist"]');
  }

  function pluginsTabIn(list, id) {
    var tabs = list.querySelectorAll('[role="tab"]');
    var prefix = tabs.length > 1 ? tabs[0].id || '' : '';
    for (var i = 1; i < tabs.length && prefix; i++) {
      var other = tabs[i].id || '';
      var n = 0;
      while (n < prefix.length && prefix.charAt(n) === other.charAt(n)) n++;
      prefix = prefix.slice(0, n);
    }
    prefix = prefix.slice(0, prefix.lastIndexOf('-') + 1);
    if (!prefix) return byName(list, '[role="tab"]', LABELS.pluginsTab[id] || []);
    for (var j = 0; j < tabs.length; j++) {
      if (tabs[j].id === prefix + id) return tabs[j];
    }
    return null;
  }

  function selected(tab) {
    return tab.getAttribute('aria-selected') === 'true';
  }

  async function openPluginsTab(r, id) {
    var main = function () { return document.querySelector('[data-slot="main"]'); };
    var backs = 0;
    var pressedAt = 0;
    var tab = await waitFor(function () {
      var list = pluginsTabList();
      if (list) return pluginsTabIn(list, id);
      if (backs < 3 && Date.now() - pressedAt > 600) {
        var root = main();
        var back = root && (byName(root, 'button', LABELS.pluginsBack) || root.querySelector(PLUGINS_CRUMB));
        if (press(r, back)) {
          backs++;
          pressedAt = Date.now();
        }
      }
      return null;
    }, 6000, r);
    if (!tab) return false;
    if (selected(tab)) return live(r);
    return press(r, tab);
  }

  async function openRightbar(r, kind) {
    var rightbar = function () { return document.querySelector('[data-slot="rightbar"]'); };
    var entryOf = function () { return byName(rightbar(), 'button', LABELS[kind] || []); };
    var first = await waitFor(function () {
      return entryOf() || byName(document, 'button', LABELS.openRightbar) ||
        byName(rightbar(), 'button', LABELS.newTab);
    }, 8000, r);
    if (!first) return false;
    if (first !== entryOf() && !press(r, first)) return false;
    return press(r, await waitFor(entryOf, 4000, r));
  }

  async function startNewSession(r, confirm) {
    var button = await waitFor(function () {
      var side = sidebar();
      if (!side) return null;
      return side.querySelector('button[class*="_newSession"]') || byName(side, 'button', LABELS.newSession);
    }, 8000, r);
    var previous = confirm ? composerSession(composerEditor()) : null;
    var stored = confirm ? storedSession() : null;
    var blank = confirm && !!previous && blankConversation(composerEditor());
    if (!press(r, button)) return false;
    if (confirm) {
      var blankSince = null;
      var editor = await waitFor(function () {
        var candidate = composerEditor();
        var id = composerSession(candidate);
        if (id && id !== previous && id !== stored) {
          r.confirmedSession = id;
          return candidate;
        }
        if (!blank || id !== previous || !blankConversation(candidate)) {
          blankSince = null;
          return null;
        }
        if (blankSince === null) blankSince = Date.now();
        if (Date.now() - blankSince < BLANK_SETTLE_MS) return null;
        r.confirmedSession = id;
        return candidate;
      }, 10000, r);
      return !!editor;
    }
    await sleep(500);
    return true;
  }

  function composerSession(editor) {
    var conversation = editor && editor.closest('[data-conversation-content][data-conversation-session]');
    return conversation && conversation.getAttribute('data-conversation-session');
  }

  function blankConversation(editor) {
    var conversation = editor && editor.closest('[data-conversation-content][data-conversation-session]');
    return !!conversation && conversation.getAttribute('data-content-phase') === 'hero' &&
      !(editor.textContent || '').trim() && attachmentCount(editor) === 0;
  }

  function composerEditor() {
    var editors = document.querySelectorAll('[data-lexical-editor="true"][contenteditable="true"]');
    for (var i = editors.length - 1; i >= 0; i--) {
      if (editors[i].getClientRects().length) return editors[i];
    }
    return null;
  }

  function post(channel, value) {
    try {
      if (window[channel]) window[channel].postMessage(JSON.stringify(value));
    } catch (e) {}
  }

  function attachmentCount(editor) {
    if (editor) {
      var card = editor.closest('[data-composer-card]');
      if (!card) return 0;
      var rails = card.querySelectorAll('[role="group"][aria-label="Pending attachments"], [role="group"][aria-label="待发送附件"]');
      var count = 0;
      for (var i = 0; i < rails.length; i++) count += rails[i].children.length;
      return count;
    }
    return document.querySelectorAll('[data-attachment-id], [data-file-reference], [data-lexical-decorator="true"]').length;
  }

  window.__dshAppPendingAttachmentCount = function () {
    var editor = composerEditor();
    return editor ? attachmentCount(editor) : 0;
  };

  window.__dshAppCompose = async function (draft) {
    var result = { text: false, files: 0 };
    if (draft && typeof draft.requestId === 'string') result.requestId = draft.requestId;
    var opening = window.__dshAppOpening;
    var opened;
    try { opened = await opening; } catch (e) { opened = false; }
    if (draft && draft.requireOpenedTarget === true) {
      if (window.__dshAppOpening === opening) window.__dshAppOpening = undefined;
      if (opening !== undefined && opened !== true) return post('DshAppCompose', result);
    }
    var editor = await waitFor(composerEditor, 10000);
    if (!editor) return post('DshAppCompose', result);
    if (draft && draft.requireOpenedTarget === true && opening && opening.newSessionBinding &&
        composerSession(editor) !== opening.newSessionBinding.confirmedSession) return post('DshAppCompose', result);
    var text = (draft && draft.text) || '';
    var files = (draft && draft.files) || [];
    editor.focus();
    var before = editor.textContent || '';
    var attachmentEditor = draft && draft.composerAttachmentCount === true ? editor : null;
    var beforeFiles = attachmentCount(attachmentEditor);
    try {
      var data = new DataTransfer();
      if (text) data.setData('text/plain', text);
      files.forEach(function (f) {
        var raw = atob(f.data || '');
        var bytes = new Uint8Array(raw.length);
        for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
        data.items.add(new File([bytes], f.name, { type: f.type || 'application/octet-stream' }));
      });
      editor.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
    } catch (e) {}
    await sleep(400);
    var probe = text.trim().slice(0, 24);
    var landed = function () { return !probe || (editor.textContent || '').indexOf(probe) >= 0; };
    var canFallback = !draft || draft.guardTextFallback !== true ||
      (editor.isConnected && document.activeElement === editor);
    if (text && !landed() && (editor.textContent || '') === before && canFallback) {
      try { document.execCommand('insertText', false, text); } catch (e) {}
      await sleep(200);
    }
    result.text = !!text && landed();
    result.files = Math.max(0, attachmentCount(attachmentEditor) - beforeFiles);
    post('DshAppCompose', result);
  };

  function hop(target) {
    if (target.hopped) return report(false, 'session');
    try {
      localStorage.setItem(STORE, JSON.stringify({ sessionId: target.session }));
      sessionStorage.setItem(PENDING, JSON.stringify(Object.assign({}, target, { hopped: true })));
      var url = new URL(location.href);
      url.searchParams.set(HOP_PARAM, String(Date.now()));
      location.replace(url.toString());
    } catch (e) {
      return report(false, 'session');
    }
  }

  function labelsOf(list) {
    var labels = [];
    (Array.isArray(list) ? list : []).forEach(function (l) {
      var label = typeof l === 'string' ? l.replace(/\s+/g, ' ').trim() : '';
      if (label && labels.indexOf(label) < 0) labels.push(label);
    });
    return labels;
  }

  function finish(r, ok, step) {
    if (current === r) current = null;
    if (!r.stopped) report(ok, ok ? null : step);
    return !r.stopped && ok;
  }

  function start(target) {
    if (current) current.stopped = true;
    var r = (current = { booted: false, stopped: false, until: Infinity });
    var opening = run(r, target);
    if (target.newSession && target.confirmNewSession === true) opening.newSessionBinding = r;
    return opening;
  }

  async function run(r, target) {
    if (!(await waitFor(sidebar, 15000, r))) return finish(r, false, 'boot');
    r.booted = true;
    r.until = Date.now() + STEPS_MS;
    if (target.session) {
      if (storedSession() !== target.session) return finish(r, false, 'session');
      var shown = await waitFor(function () {
        return document.querySelector('[data-slot="conversation.session"]');
      }, 3000, r);
      if (!shown) {
        if (target.hopped || !live(r)) return finish(r, false, 'session');
        if (current === r) current = null;
        return hop(target);
      }
    }
    var ok = true;
    var step = null;
    var labels = labelsOf(target.pluginItem);
    if (target.panel === 'cordis') {
      step = 'cordis';
      ok = await openCordis(r);
    } else if (target.panel) {
      step = 'panel';
      ok = await openPanel(r, target.panel);
      if (ok && target.panel === 'plugins' && target.pluginsTab) {
        step = 'pluginsTab';
        ok = await openPluginsTab(r, target.pluginsTab);
      }
    } else if (target.settings) {
      step = 'settings';
      ok = await openSettings(r, target.settings, target.settingsLabels, target.settingsPackage);
    } else if (target.pluginItem && target.pluginItem.length) {
      step = 'pluginItem';
      ok = labels.length > 0 && (await openPluginItem(r, labels));
    } else if (target.rightbar) {
      step = 'rightbar';
      ok = await openRightbar(r, target.rightbar);
    } else if (target.newSession) {
      step = 'newSession';
      ok = await startNewSession(r, target.confirmNewSession === true);
    } else if (target.sidebar) {
      step = 'sidebar';
      await sleep(400);
      if (!live(r)) {
        ok = false;
      } else if (window.__dshApp && window.__dshApp.sidebarOpen) {
        if (!window.__dshApp.sidebarOpen()) window.__dshApp.toggleSidebar();
      } else {
        press(r, byName(sidebar(), 'button', LABELS.openSidebar));
      }
    }
    return finish(r, ok, step);
  }

  window.__dshAppOpen = function (target) {
    if (!target) return;
    if (target.session && storedSession() !== target.session) {
      if (current) current.stopped = true;
      current = null;
      return hop(target);
    }
    window.__dshAppOpening = start(target);
  };

  try {
    var here = new URL(location.href);
    if (here.searchParams.has(HOP_PARAM)) {
      here.searchParams.delete(HOP_PARAM);
      history.replaceState(history.state, '', here.toString());
    }
  } catch (e) {}
  var pending = null;
  try {
    pending = JSON.parse(sessionStorage.getItem(PENDING) || 'null');
    sessionStorage.removeItem(PENDING);
  } catch (e) {}
  if (pending) window.__dshAppOpening = start(pending);
})();
