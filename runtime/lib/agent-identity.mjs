// Preserve the upstream source banner. Only adapt the bundled clients' own
// strings, never search/replace prompts, user paths or tool output at runtime.
export function withPuaIdentity(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  for (const [from, to] of [
    ['name: "dsh-tui", title: "dsh-TUI"', 'name: "pua", title: "PUA"'],
    ['`dsh-tui/${options.appVersion', '`pua/${options.appVersion'],
    ['"dsh-tui-claude-flags-"', '"pua-claude-flags-"'],
    ['const provider = "dshtui-" + valid.id', 'const provider = "pua-" + valid.id'],
    // Imported settings can still point to a profile created by an earlier Host.
    ['provider.startsWith("dshtui-")', 'provider.startsWith("pua-") || provider.startsWith("dshtui-")'],
  ]) {
    if (source.split(from).length !== 2) throw Error('Review PUA client identity at ' + from);
    source = source.replace(from, to);
  }
  source = source
    .replaceAll('DSH_TUI_CODEX_', 'PUA_CODEX_')
    .replaceAll(/dsh-tui --backend (\S+) --resume(?=[ =])/g, 'pua attach --agent $1 --session')
    .replaceAll('this dsh-tui (validated', 'this version of PUA (validated')
    .replaceAll('dsh-tui', 'PUA');
  return Buffer.from(source);
}
