(function () {
  if (window.__dshAppBack) return;

  var MODAL = '[role="dialog"][aria-modal="true"], [role="menu"]';
  var POPUP = '[role="dialog"]:not([aria-modal="true"]), [role="listbox"], [data-cordis-panel]';
  var SETTLE_MS = 500;
  var tries = null;

  function shown(el) {
    return !!el && el.isConnected && el.getClientRects().length > 0;
  }

  function lastShown(selector, root) {
    var all = (root || document).querySelectorAll(selector);
    for (var i = all.length - 1; i >= 0; i--) {
      if (shown(all[i])) return all[i];
    }
    return null;
  }

  function attempt(el) {
    if (!tries || tries.el !== el) tries = { el: el, n: 0, at: 0 };
    return tries;
  }

  function settling(t) {
    return t.n > 0 && Date.now() - t.at < SETTLE_MS;
  }

  function editable(el) {
    return !!el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName));
  }

  function key(target, type) {
    target.dispatchEvent(
      new KeyboardEvent(type, { key: 'Escape', code: 'Escape', keyCode: 27, which: 27, bubbles: true, cancelable: true })
    );
  }

  function escape() {
    var active = document.activeElement;
    if (editable(active)) active.blur();
    var target = document.activeElement || document.body;
    key(target, 'keyup');
    key(target, 'keydown');
    key(target, 'keyup');
  }

  function touchOutside() {
    var init = { bubbles: true, cancelable: true, pointerType: 'touch', isPrimary: true };
    document.body.dispatchEvent(new PointerEvent('pointerdown', init));
    document.body.dispatchEvent(new PointerEvent('pointerup', init));
  }

  function dismiss(layer) {
    if (layer.getAttribute('role') === 'menu') return touchOutside();
    var mask = layer.previousElementSibling;
    if (mask && mask.getAttribute('aria-hidden') === 'true' && /_mask/.test(mask.className)) return mask.click();
    var close = layer.querySelector('button[class*="_close"]');
    if (close) close.click();
  }

  function frame() {
    return document.querySelector('[data-slot="root"] > [class*="_frame"]');
  }

  function step() {
    var layer = lastShown(MODAL);
    if (layer) {
      var t = attempt(layer);
      if (settling(t)) return 'layer';
      if (t.n >= 2) return 'none';
      if (t.n === 0) escape();
      else dismiss(layer);
      t.n++;
      t.at = Date.now();
      return 'layer';
    }

    var popup = lastShown(POPUP);
    if (popup) {
      var p = attempt(popup);
      if (settling(p)) return 'popup';
      if (p.n === 0) {
        touchOutside();
        p.n++;
        p.at = Date.now();
        return 'popup';
      }
    }

    var app = window.__dshApp;
    var appLayout = document.documentElement.getAttribute('data-dsh-app-layout');
    if (app && appLayout === 'drawer' && app.sidebarOpen()) {
      app.closeSidebar();
      return 'drawer';
    }
    var f = frame();
    if (appLayout !== 'drawer' && f && f.hasAttribute('data-sidebar-drawer') && !f.hasAttribute('data-sidebar-collapsed')) {
      var fold = lastShown('[data-slot="sidebar"] [class*="_logoRow"] button[class*="_iconButton"]');
      if (fold) {
        fold.click();
        return 'drawer';
      }
    }

    if (f && f.getAttribute('data-rightbar-fullscreen') === 'true') {
      var fold = lastShown('[data-slot="rightbar"] button[data-sidebar-right-toggle]');
      if (fold) {
        fold.click();
        return 'panel';
      }
    }

    var main = document.querySelector('[data-slot="main"]');
    if (!main) return 'none';

    var crumb =
      lastShown(':scope > section button[class*="_crumb"]', main) ||
      lastShown('nav[class*="_crumbs"] button[class*="_crumb"]', main);
    if (crumb) {
      crumb.click();
      return 'page';
    }

    if (main.firstElementChild && !main.querySelector(':scope > [data-slot="main.conversation"]')) {
      var id = storedSession();
      var row =
        id &&
        document.querySelector(
          '[data-slot="sidebar"] [role="treeitem"][data-row-key="session:' + CSS.escape(id) + '"]:not([aria-description])'
        );
      if (row) {
        row.click();
        return 'chat';
      }
    }

    return 'none';
  }

  function storedSession() {
    try {
      return (JSON.parse(localStorage.getItem('dsh.sessions.current') || '{}') || {}).sessionId || null;
    } catch (e) {
      return null;
    }
  }

  window.__dshAppBack = function () {
    try {
      return step();
    } catch (e) {
      return 'none';
    }
  };
})();
