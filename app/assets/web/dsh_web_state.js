(function () {
  if (window.__dshAppState) return;
  var KEY = 'dsh.sessions.current';

  function current() {
    try {
      return (JSON.parse(localStorage.getItem(KEY) || '{}') || {}).sessionId || null;
    } catch (e) {
      return null;
    }
  }

  var reported;
  function report() {
    var id = current();
    if (id === reported) return;
    reported = id;
    try {
      if (window.DshAppState) window.DshAppState.postMessage(JSON.stringify({ session: id }));
    } catch (e) {}
  }

  function watch(name) {
    var original = Storage.prototype[name];
    Storage.prototype[name] = function (key) {
      var result = original.apply(this, arguments);
      if (this === window.localStorage && (key === KEY || name === 'clear')) report();
      return result;
    };
  }
  watch('setItem');
  watch('removeItem');
  watch('clear');

  window.__dshAppState = { session: current };
  report();
})();
