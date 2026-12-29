(function () {
  if (window.__dshApp) return;
  var defaults = document.createElement('style');
  defaults.id = 'dsh-app-phone-layers';
  defaults.textContent = '@layer dsh-app-touch-defaults { @media (pointer: coarse) { ' +
    ':where(:root[data-dsh-app-layout] [data-slot="main"] :is(a, span)[role="button"]:not([hidden], [hidden] *, [data-dsh-adapt="off"], [data-dsh-adapt="off"] *)) ' +
    '{ display: inline-block; } } }';
  document.head.insertBefore(defaults, document.head.firstChild);
  var OPEN = 'data-dsh-app-drawer';

  function drawer() {
    if (document.documentElement.getAttribute('data-dsh-app-layout') !== 'drawer') return false;
    var f = frame();
    return !f || !f.hasAttribute('data-sidebar-drawer');
  }

  function frame() {
    return document.querySelector('[data-slot="root"] > [class*="_frame"]');
  }
  function expanded() {
    var f = frame();
    return !!f && !f.hasAttribute('data-sidebar-collapsed');
  }
  function rightPanel() {
    var f = frame();
    return !!f && !f.hasAttribute('data-rightbar-collapsed');
  }
  function toggleButton() {
    return document.querySelector(
      '[data-slot="sidebar"] [class*="_logoRow"] button[class*="_iconButton"]'
    );
  }
  var toggling = false;
  function setExpanded(open) {
    if (expanded() === open) return;
    var b = toggleButton();
    if (!b) return;
    toggling = true;
    try {
      b.click();
    } finally {
      toggling = false;
    }
  }

  function sidebarOpen() {
    if (!drawer()) return expanded();
    var f = frame();
    return !!f && f.hasAttribute(OPEN);
  }
  function setSidebar(open) {
    if (!drawer()) return setExpanded(open);
    var f = frame();
    if (!f || f.hasAttribute(OPEN) === open) return;
    if (open) {
      setExpanded(true);
      f.setAttribute(OPEN, '');
    } else {
      f.removeAttribute(OPEN);
      if (rightPanel()) setTimeout(function () { if (!sidebarOpen()) setExpanded(false); }, 360);
    }
  }

  var settleTimer = 0;
  function settle(tries) {
    clearTimeout(settleTimer);
    if (!drawer()) return;
    var f = frame();
    if (!f || !toggleButton()) {
      if (tries > 0) settleTimer = setTimeout(function () { settle(tries - 1); }, 200);
      return;
    }
    if (!f.hasAttribute(OPEN)) setExpanded(!rightPanel());
  }
  settle(50);

  document.addEventListener(
    'click',
    function (e) {
      if (toggling || !drawer() || !e.target || !e.target.closest) return;
      var b = e.target.closest('[data-slot="sidebar"] [class*="_logoRow"] button[class*="_iconButton"]');
      if (!b) return;
      e.preventDefault();
      e.stopPropagation();
      setSidebar(!sidebarOpen());
    },
    true
  );

  var pending = false;
  var swallowClick = false;
  function outsideDrawer(e) {
    if (!drawer() || !sidebarOpen()) return false;
    var f = frame();
    var side = f.querySelector('[class*="_sidebarCol"]');
    if (!side || e.clientX <= side.getBoundingClientRect().right) return false;
    var t = e.target;
    return t === side || (f.contains(t) && !side.contains(t));
  }
  document.addEventListener(
    'pointerdown',
    function (e) {
      if (!outsideDrawer(e)) return;
      e.preventDefault();
      e.stopPropagation();
      pending = true;
    },
    true
  );
  function lifted(e) {
    if (!pending) return;
    pending = false;
    e.stopPropagation();
    swallowClick = true;
    setTimeout(function () { swallowClick = false; }, 400);
    setSidebar(false);
  }
  document.addEventListener('pointerup', lifted, true);
  document.addEventListener('pointercancel', lifted, true);
  ['mousedown', 'mouseup', 'touchend'].forEach(function (type) {
    document.addEventListener(
      type,
      function (e) {
        if (pending || swallowClick) e.stopPropagation();
      },
      true
    );
  });
  document.addEventListener(
    'click',
    function (e) {
      if (toggling) return;
      if (swallowClick) {
        swallowClick = false;
        e.preventDefault();
        e.stopPropagation();
        return;
      }
      if (!drawer() || !sidebarOpen()) return;
      var side = frame().querySelector('[class*="_sidebarCol"]');
      if (!side || !side.contains(e.target)) return;
      if (e.target.closest('[class*="_rowActions"], [aria-haspopup], [aria-expanded]')) return;
      var dest = e.target.closest(
        '[role="treeitem"][class*="_sessionRow"], button[class*="_newSession"], button[class*="_brand"], button[class*="_panelRow"]'
      );
      if (dest) setTimeout(function () { setSidebar(false); }, 80);
    },
    true
  );

  function syncBackground() {
    if (!document.body) return;
    var bg = getComputedStyle(document.body).backgroundColor;
    if (bg && bg !== 'rgba(0, 0, 0, 0)' && document.documentElement.style.backgroundColor !== bg) {
      document.documentElement.style.backgroundColor = bg;
    }
  }
  syncBackground();
  var layout = document.documentElement.getAttribute('data-dsh-app-layout');
  new MutationObserver(function () {
    syncBackground();
    var now = document.documentElement.getAttribute('data-dsh-app-layout');
    if (now === layout) return;
    layout = now;
    if (now !== 'drawer') {
      var f = frame();
      if (f) f.removeAttribute(OPEN);
    }
    settleTimer = setTimeout(function () { settle(10); }, 300);
  }).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['class', 'data-theme', 'data-color-scheme', 'data-dsh-app-layout'],
  });
  var watch = { attributes: true, attributeFilter: ['class', 'data-theme', 'data-color-scheme'] };
  function watchBody() {
    syncBackground();
    new MutationObserver(syncBackground).observe(document.body, watch);
  }
  if (document.body) watchBody();
  else document.addEventListener('DOMContentLoaded', watchBody);
  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', function () {
    setTimeout(syncBackground, 50);
  });

  window.__dshApp = {
    toggleSidebar: function () { setSidebar(!sidebarOpen()); },
    closeSidebar: function () { setSidebar(false); },
    sidebarOpen: sidebarOpen,
  };
})();
