// Keep protocol subcommands and channel options under the adapter's control.
// Apply the same extension to both copies and fail the build on upstream drift.
export function withLaunchOptions(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  for (const [from, to] of [
    // Built-in adapters used a local picture count in addition to their byte
    // budgets. Keep a numeric capability for clients without imposing a count.
    ...[[5, 20], [20, 20], [5, 8]].map(([mb, count]) => {
      const field = `maxImageBytes: ${mb} * 1024 * 1024,\n  maxImagesPerMessage: `;
      return [field + count + ',', field + 'Number.MAX_SAFE_INTEGER,'];
    }),
    ['args: ["app-server", ...launch.args]', 'args: [...host.launchArgs ?? [], "app-server", ...launch.args]'],
    ['const rejoinNativeDaemon = target.kind !== "resume"', 'const rejoinNativeDaemon = host.sharedCodex || host.launchArgs?.length || target.kind !== "resume"'],
    ['let hub = acquireCodexHub(settings, deps);\n  let release = hub.retain();',
      `const shared = await host.sharedCodex?.(settings, host.launchArgs,
    options => acquireCodexHub(options, { ...deps, handshakeTimeoutMs: 5000, restartDelaysMs: [] }),
    config => codexAuthRoute(config, env).firstParty, host.debug);
  let hub = shared?.hub ?? acquireCodexHub(settings, deps);
  let release = shared?.release ?? hub.retain();`],
    ['catalogSource: catalogSource(settings.env, hub.info?.codexHome),', 'sharedSandbox: shared?.sandbox,\n      catalogSource: catalogSource(settings.env, hub.info?.codexHome),'],
    // An idle or restored thread may never receive a limits notification. Read
    // once without submitting a command or delaying the first frame.
    ['const accountUsage = deps.auth?.source !== "channel";',
      `const accountUsage = deps.auth?.source !== "channel";
  let limitsUpdated = false;`],
    ['if (method === NOTIFY.accountRateLimitsUpdated) {',
      `if (method === NOTIFY.accountRateLimitsUpdated) {
      limitsUpdated = true;`],
    ['const rememberedColor = deps.prefs.read().colors?.[threadId];',
      `if (["codex-login", "dsh-auth"].includes(deps.auth?.source)) {
    hub.call(CLIENT.accountRateLimitsRead, {}, { timeoutMs: 10000 }).then(answer => {
      if (disposing || permanentlyLost || limitsUpdated) return;
      const snapshot = answer?.rateLimits ?? answer?.rateLimitsByLimitId?.codex;
      const { view } = rateLimitOf({ rateLimits: snapshot });
      if (view) emit([{ type: "rate-limit", info: view }], "none");
    }).catch(() => debug("codex: account limits unavailable"));
  }
  const rememberedColor = deps.prefs.read().colors?.[threadId];`],
    ['const startOverrides = resolveCodexStartOptions(startPrefs, deps.config, deps.host.sandboxAvailable, deps.host.mcpServers);',
      `const startOverrides = resolveCodexStartOptions(startPrefs, deps.config, deps.host.sandboxAvailable, deps.host.mcpServers);
  if (deps.sharedSandbox && !startPrefs.mode) startOverrides.sandbox = deps.sharedSandbox;`],
    ['return openClaudeSession({\n      sdk,', 'return openClaudeSession({\n      sdk: host.configureClaudeSdk?.(sdk) ?? sdk,'],
    ['const initialLaunch = { ...selectedLaunch, env: snapshotLaunchEnv(selectedLaunch.env) };',
      `const initialLaunch = { ...selectedLaunch, env: snapshotLaunchEnv(selectedLaunch.env) };
  const sharedAcp = await host.sharedAcp?.(initialLaunch, AcpConnection);`],
    ['const startConnection = (next) => {\n    const agent = new AcpConnection(next, {',
      `const startConnection = (next) => {
    const connect = sharedAcp && next === initialLaunch ? sharedAcp : handlers => new AcpConnection(next, handlers);
    const agent = connect({`],
    ['if (supportsAcpResume(init)) {', 'if (supportsAcpResume(init) && !(sharedAcp && init.agentCapabilities?.loadSession)) {'],
    ...['command: resolved', 'command'].map(key => [
      'const launch = { ' + key + ', args: spec.args,',
      'const launch = { ' + key + ', args: [...spec.args, ...host.launchArgs ?? []],',
    ]),
  ]) {
    if (source.split(from).length !== 2) throw Error('Review agent launch integration at ' + from);
    source = source.replace(from, to);
  }
  return withCodexMaintenance(source);
}

// The Host queries the native daemon with the same proxy and handshake as resume.
export function withCodexMaintenance(source) {
  const marker = '    fingerprint,\n    get diagnostics()';
  if (source.split(marker).length !== 2 || !source.includes('function acquireCodexHub('))
    throw Error('Review Codex app-server maintenance integration');
  return Buffer.from(source.replace(marker, '    get pid() { return transport?.pid; },\n' + marker) +
    '\nexport { acquireCodexHub };\nexport function codexHubPids() { return [...registry.values()].map(hub => hub.pid); }\n');
}
