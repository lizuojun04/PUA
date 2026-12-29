(function () {
  if (window.__dshAppSidebar) return;

  var CHANNEL = 'DshAppSidebar';

  function frame() {
    return document.querySelector('[data-slot="root"] > [class*="_frame"]');
  }

  function open() {
    if (document.documentElement.getAttribute('data-dsh-app-layout') === 'drawer') return false;
    var f = frame();
    return !!f && f.hasAttribute('data-sidebar-drawer') && !f.hasAttribute('data-sidebar-collapsed');
  }

  var last = false;
  function report() {
    var now = open();
    if (now === last) return;
    last = now;
    try {
      var channel = window[CHANNEL];
      if (channel && channel.postMessage) channel.postMessage(now ? 'open' : 'closed');
    } catch (e) {
    }
  }

  var watched = null;
  var frameObserver = new MutationObserver(report);
  function bind() {
    var f = frame();
    if (f === watched) return;
    frameObserver.disconnect();
    watched = f;
    if (f) {
      frameObserver.observe(f, {
        attributes: true,
        attributeFilter: ['data-sidebar-drawer', 'data-sidebar-collapsed'],
      });
    }
    report();
  }

  new MutationObserver(bind).observe(document.documentElement, { childList: true, subtree: true });
  new MutationObserver(report).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['data-dsh-app-layout'],
  });
  window.__dshAppSidebar = true;
  bind();
})();
