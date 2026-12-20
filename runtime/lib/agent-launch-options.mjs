// Keep protocol subcommands and channel options under the adapter's control.
// Apply the same extension to both copies and fail the build on upstream drift.
export function withLaunchOptions(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  for (const [from, to] of [
    ['args: ["app-server", ...launch.args]', 'args: [...host.launchArgs ?? [], "app-server", ...launch.args]'],
    ['const rejoinNativeDaemon = target.kind !== "resume"', 'const rejoinNativeDaemon = host.launchArgs?.length || target.kind !== "resume"'],
    ['return openClaudeSession({\n      sdk,', 'return openClaudeSession({\n      sdk: host.configureClaudeSdk?.(sdk) ?? sdk,'],
    ...['command: resolved', 'command'].map(key => [
      'const launch = { ' + key + ', args: spec.args,',
      'const launch = { ' + key + ', args: [...spec.args, ...host.launchArgs ?? []],',
    ]),
  ]) {
    if (source.split(from).length !== 2) throw Error('Review agent launch integration at ' + from);
    source = source.replace(from, to);
  }
  return Buffer.from(source);
}
