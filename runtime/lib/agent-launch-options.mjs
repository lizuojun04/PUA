import { withAgentActivity } from "./agent-activity.mjs";
export function withLaunchOptions(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  // ACP load replays history and leaves the session usable on this connection.
  // Reserve resume for peers that cannot load history.
  const replay = source.match(/if \(supportsAcpResume\(init\)\) \{\n +if \(init\.agentCapabilities\?\.loadSession === true\) \{[\s\S]*?await replay\.close\(\);\n +\}\n +\}/);
  if (!replay) throw Error('Review ACP session restoration');
  for (const [from, to] of [
    // Antigravity emits "done" in update_steps, while ACP plan uses "completed".
    ['const status = step?.status;', 'const status = step?.status === "done" ? "completed" : step?.status;'],
    // Resume already returns the active model. Load the optional catalog via
    // models.list, without holding up thread history or permission handling.
    ['controls.initialize(), tasks.initialize()', 'controls.initialize(deps.target.kind !== "resume"), tasks.initialize()'],
    ['async initialize() {\n      await Promise.all([\n        models().catch',
      'async initialize(loadModels) {\n      await Promise.all([\n        loadModels && models().catch'],
    ['  const images = init.agentCapabilities?.promptCapabilities?.image === true;\n', ''],
    ['    ...images ? { images: { limits: IMAGE_LIMITS } } : {},', '    images: { limits: IMAGE_LIMITS },'],
    [`    if (images) {
      for (const image of input.images ?? []) {
        const bytes = await image.read(signal);
        signal.throwIfAborted();
        blocks.push({ type: "image", data: Buffer.from(bytes).toString("base64"), mimeType: image.mediaType ?? "image/png" });
      }
    }`,
      `    for (const image of input.images ?? []) {
      const bytes = await image.read(signal);
      signal.throwIfAborted();
      blocks.push({ type: "image", data: Buffer.from(bytes).toString("base64"), mimeType: image.mediaType ?? "image/png" });
    }`],
    ['const settings = { model: opened.model, effort: opened.effort,',
      'const settings = { serviceTier: response.serviceTier, model: opened.model, effort: opened.effort,'],
    ['const acknowledge = (applied) => {',
      `const acknowledge = (applied) => {
    if ("serviceTier" in applied && settings.serviceTier !== applied.serviceTier) {
      settings.serviceTier = applied.serviceTier;
      deps.commandsChanged(false);
    }`],
    ['    get planSupported() {',
      `    async serviceTiers() {
      if (!settingsSupported || deps.mappedModels().length) return [];
      if (rows === void 0) await models().catch(error => deps.debug("codex: " + errorText2(error)));
      return arr3(currentRow()?.serviceTiers).flatMap(({ name, id, description }) => {
        if (!id || !/^[a-z0-9_-]+$/i.test(name ?? "")) return [];
        return [{
          name: name.toLowerCase(), description, active: settings.serviceTier === id,
          async select(enabled) {
            const serviceTier = enabled ? id : null;
            await hub.call(CLIENT.threadSettingsUpdate, { threadId: deps.threadId(), serviceTier });
            acknowledge({ serviceTier });
          }
        }];
      });
    },
    get planSupported() {`],
    ['    planSupported: () => controls.planSupported,',
      '    serviceTiers: controls.serviceTiers,\n    planSupported: () => controls.planSupported,'],
    ['    mappedModels: () => Object.entries(channelModels)',
      '    commandsChanged: refresh => commands.changed(refresh),\n    mappedModels: () => Object.entries(channelModels)'],
    ['    prefs.write({ model: ref.model, ...effortChanged',
      '    deps.commandsChanged();\n        prefs.write({ model: ref.model, ...effortChanged'],
    ['  const changed = () => {\n    skills = void 0;',
      '  const changed = (refreshSkills = true) => {\n    if (refreshSkills) skills = void 0;'],
    ['    { name: "usage", description: codexText("codex-command-usage") },',
      `    { name: "usage", description: codexText("codex-command-usage") },
    ...tiers.map(({ name, description, active }) => ({
      name, active, description: [active ? "On" : "Off", description].filter(Boolean).join(" · "), argumentHint: "[on|off]"
    })),`],
    [`  const reserved = /* @__PURE__ */ new Set([
    "review",
    "diff",
    "plan",
    "usage",
    ...CAPABILITY_COMMANDS.filter(([capability]) => manifest.capabilities?.includes(capability) === true).map(([, command]) => command)
  ]);
`, ''],
    ['reserved.has(key) || seen.has(key)', 'seen.has(key)'],
    ['  const list = async () => [\n    { name: "review",',
      `  const list = async () => {
    const [tiers, available] = await Promise.all([deps.serviceTiers(), loadSkills()]);
    return [
    { name: "review",`],
    ['(await loadSkills()).map((skill) => ({ name: str3(skill.name)', 'available.map((skill) => ({ name: "$" + str3(skill.name)'],
    ['  ];\n  const changed = (refreshSkills = true) => {', '    ];\n  };\n  const changed = (refreshSkills = true) => {'],
    ['      if (match === null) return void 0;\n      const name = match[1].toLowerCase();',
      String.raw`      if (match === null) {
        const keys = new Set(Array.from(input.text.matchAll(/(?:^|\s)\$([a-z0-9][a-z0-9_-]*)(?![a-z0-9_-])/giu), m => m[1].toLowerCase()));
        if (!keys.size) return void 0;
        const available = new Map((await loadSkills()).map(skill => [skill.name.toLowerCase(), skill]));
        const refs = [];
        for (const key of keys) {
          const skill = available.get(key);
          if (skill) refs.push({ type: "skill", name: skill.name, path: skill.path });
        }
        if (!refs.length) return void 0;
        return deps.submit(input, placement, [...userInputOf(input), ...refs]);
      }
      const name = match[1].toLowerCase();`],
    [`        default: {
          const skill = (await loadSkills()).find((row) => str3(row.name)?.toLowerCase() === name);
          const path = str3(skill?.path);
          if (skill === void 0 || path === void 0) return void 0;
          const text2 = args.trim();
          const wire = [{ type: "skill", name: str3(skill.name), path }, { type: "text", text: text2, text_elements: [] }];
          return deps.submit(input, placement, wire);
        }`, '        default: return void 0;'],
    ['      switch (name) {\n        case "review": {',
      `      const tier = (await deps.serviceTiers()).find(t => t.name === name);
      if (tier) {
        if (deps.busy()) return { accepted: false, reason: codexText("codex-command-idle"), dropped: true, command: true };
        const value = args.trim().toLowerCase();
        if (value && value !== "on" && value !== "off") return { accepted: false, reason: "/" + name + " [on|off]", dropped: true, command: true };
        const enabled = value ? value === "on" : !tier.active;
        if (enabled !== tier.active) await tier.select(enabled);
        output("/" + name + (enabled ? " on" : " off"), name);
        claim(input);
        return { accepted: true };
      }
      switch (name) {
        case "review": {`],
    ['    capability: { list },\n    changed,', '    capability: { list, refresh: () => { skills = void 0; return list(); } },\n    changed,'],
    ...[[5, 20], [20, 20], [5, 8]].map(([mb, count]) => {
      const field = `maxImageBytes: ${mb} * 1024 * 1024,\n  maxImagesPerMessage: `;
      return [field + count + ',', field + 'Number.MAX_SAFE_INTEGER,'];
    }),
    ['args: ["app-server", ...launch.args]', 'args: [...host.launchArgs ?? [], "app-server", ...launch.args]'],
    ['function probeCodexVersion(executable, env = process.env) {',
      `// Even --version runs Codex's arg0 cleanup. Read the manifest of the
// executable's actual release, never that of a different CLI on PATH.
async function standaloneVersion(file) {
  const { access, readFile, realpath, constants } = require("node:fs/promises");
  const { join, dirname } = require("node:path");
  try {
    const binary = await realpath(file);
    const root = dirname(dirname(binary));
    if (binary !== join(root, 'bin/codex')) return;
    const info = JSON.parse(await readFile(join(root, 'codex-package.json'), 'utf8'));
    if (info.variant !== 'codex' || info.entrypoint !== 'bin/codex' || typeof info.version !== 'string') return;
    await access(binary, constants.X_OK);
    return info.version;
  } catch {
    // Non-standalone installations still need the ordinary executable probe.
  }
}

async function probeCodexVersion(executable, env = process.env) {
  const version = parseCodexVersion(await standaloneVersion(executable) ?? "");
  if (version) return { version };`],
    ['const factory = deps.transportFactory ?? spawnTransport;',
      'const factory = deps.transportFactory ?? settings.daemonTransport?.(wrapper_default, MAX_LINE_BYTES) ?? spawnTransport;'],
    ['const rejoinNativeDaemon = target.kind !== "resume"',
      'const rejoinNativeDaemon = shared || (!host.sharedCodex && host.launchArgs?.length) || target.kind !== "resume"'],
    // The native daemon may have started between the initial check and resume.
    // Recheck the same provider, network and SQLite policy on a writer conflict.
    ['const daemon = acquireCodexHub({ ...settings, args: ["app-server", "proxy"], credentialMode: "codex" }, { ...deps, handshakeTimeoutMs: 5e3 });\n      const releaseDaemon = daemon.retain();',
      `const retry = await connectShared();
      if (host.sharedCodex && !retry) return void 0;
      const daemon = retry?.hub ?? acquireCodexHub({ ...settings, args: ["app-server", "proxy"], credentialMode: "codex" }, deps);
      const releaseDaemon = retry?.release ?? daemon.retain();`],
    ['const loaded = rec4(await daemon.call(CLIENT.threadLoadedList, {}, { timeoutMs: 5e3 }));\n        if (!Array.isArray(loaded?.data) || !loaded.data.includes(target.sessionId)) return void 0;',
      'if (!retry && !(await daemon.call(CLIENT.threadLoadedList, {})).data.includes(target.sessionId)) return void 0;'],
    ['if (str3(rec4(thread?.status)?.type) !== "idle") return void 0;',
      'if (!["idle", "notLoaded"].includes(thread?.status?.type)) return void 0;'],
    ['hub: daemon,\n          release: releaseDaemon,',
      'hub: daemon,\n          sharedDaemon: true,\n          sharedSandbox: retry?.sandbox,\n          release: releaseDaemon,'],
    ['if (permanentlyLost) return Promise.reject(new Error(codexText("codex-connection-failed", { err: "" })));',
      'if (permanentlyLost) return Promise.reject(new Error(codexText("codex-reconnect-incomplete")));'],
    ['submit(next, placement) {\n      if (disposing) return Promise.reject(new Error(codexText("codex-session-closed")));',
      'get needsReconnect() { return permanentlyLost; },\n    submit(next, placement) {\n      if (disposing) return Promise.reject(new Error(codexText("codex-session-closed")));'],
    ['let hub = acquireCodexHub(settings, deps);\n  let release = hub.retain();',
      `const connectShared = () => host.sharedCodex?.(settings, host.launchArgs,
    options => acquireCodexHub(options, deps),
    config => codexAuthRoute(config, env).firstParty, host.debug, target);
  const shared = await connectShared();
  let hub = shared?.hub ?? acquireCodexHub(settings, deps);
  let release = shared?.release ?? hub.retain();`],
    ['catalogSource: catalogSource(settings.env, hub.info?.codexHome),', 'sharedDaemon: hub === shared?.hub,\n      sharedSandbox: shared?.sandbox,\n      catalogSource: catalogSource(settings.env, hub.info?.codexHome),'],
    ['if (busy) await input.interrupt(false)', 'if (busy && !deps.sharedDaemon) await input.interrupt(false)'],
    ['const accountUsage = deps.auth?.source !== "channel";',
      `const accountUsage = deps.auth?.source !== "channel";
  let limitsRevision = 0;
  let limitsRead;
  let lastLimits;
  function refreshLimits() {
    if (limitsRead) return limitsRead;
    const revision = limitsRevision;
    limitsRead = hub.call(CLIENT.accountRateLimitsRead, {}, { timeoutMs: 10000 }).then(answer => {
      if (disposing || permanentlyLost || revision !== limitsRevision) return;
      const snapshot = answer?.rateLimitsByLimitId?.codex ?? answer?.rateLimits;
      const { view } = rateLimitOf({ rateLimits: snapshot });
      if (!view || JSON.stringify(view) === lastLimits) return;
      lastLimits = JSON.stringify(view);
      emit([{ type: "rate-limit", info: view }], "none");
    }).catch(() => debug("codex: account limits unavailable")).finally(() => { limitsRead = void 0; });
    return limitsRead;
  }
  const officialLimits = ["codex-login", "dsh-auth"].includes(deps.auth?.source);`],
    ['const { view, reached } = rateLimitOf(params);',
      `const { view, reached } = rateLimitOf(params);
      if (view) {
        limitsRevision++;
        lastLimits = JSON.stringify(view);
      }`],
    ['const rememberedColor = deps.prefs.read().colors?.[threadId];',
      `if (officialLimits) void refreshLimits();
  const rememberedColor = deps.prefs.read().colors?.[threadId];`],
    ['inventory: createCodexInventory({ hub, cwd: opened.cwd, codexHome, threadId: () => threadId }),',
      `inventory: createCodexInventory({ hub, cwd: opened.cwd, codexHome, threadId: () => threadId }),
      ...officialLimits ? { refreshLimits } : {},`],
    ['const startOverrides = resolveCodexStartOptions(startPrefs, deps.config, deps.host.sandboxAvailable, deps.host.mcpServers);',
      `const startOverrides = resolveCodexStartOptions(startPrefs, deps.config, deps.host.sandboxAvailable, deps.host.mcpServers);
  if (deps.sharedSandbox && !startPrefs.mode) startOverrides.sandbox = deps.sharedSandbox;`],
    ['fileClaudeChannelTokens(void 0, host.debug)', 'host.tokenStore'],
    ['fileClaudeChannelTokens(void 0, (message) => host.debug(message))', 'host.tokenStore'],
    ['fileClaudeChannelTokens(void 0, (message) => deps.host.debug(message))', 'deps.host.tokenStore'],
    [`// src/utils/credentials.ts
import { homedir as homedir4 } from "node:os";
import { join as join7 } from "node:path";
function dshHomeDir() {
  return process.env.DSH_HOME || join7(homedir4(), ".dsh");
}
function credentialStoreFiles(home = dshHomeDir()) {
  const active = join7(home, ".credentials.yaml");
  const fallback = join7(homedir4(), ".dsh", ".credentials.yaml");
  return active === fallback ? [active] : [active, fallback];
}

`, ''],
    ['function fileChannelTokens(home = dshHomeDir(),', 'function fileChannelTokens(home,'],
    ['var fileClaudeChannelTokens = fileChannelTokens;\n', ''],
    ['const files = credentialStoreFiles(home);\n  const filesFor = (ref) => ref.startsWith("CHANNEL_") ? [path] : files;', 'const filesFor = () => [path];'],
    ['return openClaudeSession({\n      sdk,', 'return openClaudeSession({\n      sdk: host.configureClaudeSdk?.(sdk) ?? sdk,'],
    ['const initialLaunch = { ...selectedLaunch, env: snapshotLaunchEnv(selectedLaunch.env) };',
      `const initialLaunch = { ...selectedLaunch, env: snapshotLaunchEnv(selectedLaunch.env) };
  const sharedAcp = await host.sharedAcp?.(initialLaunch, AcpConnection);`],
    ['const startConnection = (next) => {\n    const agent = new AcpConnection(next, {',
      `const startConnection = (next) => {
    const connect = sharedAcp && next === initialLaunch ? sharedAcp : handlers => new AcpConnection(next, handlers);
    const agent = connect({`],
    [replay[0], 'if (init.agentCapabilities?.loadSession !== true && supportsAcpResume(init)) {'],
    // A located ACP launcher can still list and load sessions when --version
    // times out. Build the normal catalog context for this exact launch.
    ['const resolved = located.executablePath;\n      let version;',
      'const resolved = located.executablePath;\n      let version, delayed;'],
    ['if (probe.failed === true || probe.timedOut === true || probe.errorCode !== void 0 || failedExit) {',
      `if (probe.timedOut || ["EAGAIN", "EBUSY", "ETXTBSY", "EMFILE", "ENFILE"].includes(probe.errorCode)) {
            delayed = probe.diagnostic;
          } else if (probe.failed === true || probe.errorCode !== void 0 || failedExit) {`],
    ['status: "ready",\n        executablePath: resolved,',
      'status: delayed ? "degraded" : "ready",\n        ...delayed ? { diagnostic: delayed } : {},\n        executablePath: resolved,'],
    ...['command: resolved', 'command'].map(key => [
      'const launch = { ' + key + ', args: spec.args,',
      'const launch = { ' + key + ', args: [...spec.args, ...host.launchArgs ?? []],',
    ]),
  ]) {
    if (source.split(from).length !== 2) throw Error('Review agent launch integration at ' + from);
    source = source.replace(from, to);
  }
  return withCodexMaintenance(withAgentActivity(source));
}

export function withCodexMaintenance(source) {
  const marker = '    fingerprint,\n    get diagnostics()';
  if (source.split(marker).length !== 2 || !source.includes('function acquireCodexHub('))
    throw Error('Review Codex app-server maintenance integration');
  return Buffer.from(source.replace(marker, '    get pid() { return transport?.pid; },\n' + marker) +
    '\nexport { acquireCodexHub, withAcpAgent };\nexport function codexHubPids() { return [...registry.values()].map(hub => hub.pid); }\n');
}
