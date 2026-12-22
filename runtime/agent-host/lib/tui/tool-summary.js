// These verbs add useful context without exposing arbitrary positional arguments.
const verbs = new Map(
  Object.entries({
    git: 'add am apply bisect blame branch checkout cherry-pick clean clone commit config describe diff fetch grep init log ls-files merge mv pull push rebase reflog remote reset restore revert rm show stash status submodule switch tag worktree',
    cargo: 'add bench build check clean clippy doc fmt install metadata publish remove run test tree update',
    npm: 'ci exec install list pack publish run start test uninstall update view',
    pnpm: 'add build exec install remove run test update',
    docker: 'build compose exec images inspect logs ps pull push run start stop',
    systemctl: 'daemon-reload disable enable is-active is-enabled list-units restart start status stop',
    flutter: 'analyze build clean pub run test',
    dart: 'analyze compile format pub run test',
    go: 'build env fmt get install list mod run test vet',
    make: 'all build clean install test',
  }).map(([cmd, list]) => [cmd, new Set(list.split(' '))]),
);

const filename = (path) =>
  path
    .split(/[\\/]/)
    .at(-1)
    .replace(/[\x00-\x1f\x7f]/g, '');

function commandName(words) {
  let i = 0;
  while (/^(?:\w+=|(?:!|if|then|elif|else|while|until|do|time|env|command|exec|sudo)$)/.test(words[i])) i++;
  if (!words[i] || /['"$`]/.test(words[i])) return '';
  const cmd = filename(words[i++]);
  if (!/^[\w.+-]+$/.test(cmd) || /^(?:fi|done|esac)$/.test(cmd)) return '';
  const known = verbs.get(cmd);
  if (known) {
    while (words[i]?.startsWith('-')) i += cmd === 'git' && ['-C', '-c'].includes(words[i]) ? 2 : 1;
    if (known.has(words[i])) return cmd + ' ' + words[i];
  }
  return cmd;
}

// Read shell structure only. Quoted scripts, command substitutions and heredoc
// bodies are opaque arguments, even when they contain line breaks or pipes.
function shellSummary(text) {
  const rows = [],
    words = [],
    documents = [],
    stack = [];
  let row = '',
    operator = '',
    word = '',
    redirect = false;
  function finishWord() {
    if (!word) return;
    if (!redirect) words.push(word);
    redirect = false;
    word = '';
  }
  function finishCommand(next) {
    finishWord();
    const cmd = commandName(words);
    if (cmd) row += (row ? ' ' + operator + ' ' : '') + cmd;
    words.length = 0;
    redirect = false;
    operator = next;
  }
  for (let i = 0; i < text.length; i++) {
    const c = text[i],
      end = stack.at(-1);
    if (c === '\\' && end !== "'") {
      if (text[++i] !== '\n') word += '_';
    } else if (end === c) {
      stack.pop();
    } else if (end === "'" || end === '`') {
      continue;
    } else if (text.startsWith('$(', i) || text.startsWith('${', i)) {
      stack.push(text[++i] === '(' ? ')' : '}');
      word += '$';
    } else if (end === '"') {
      continue;
    } else if (c === "'" || c === '"' || c === '`') {
      stack.push(c);
      word += c;
    } else if (end) {
      if (c === '(') stack.push(')');
    } else if (c === '#' && !word) {
      const newline = text.indexOf('\n', i);
      if (newline < 0) break;
      i = newline - 1;
    } else if (c === '\n') {
      finishCommand(';');
      if (row) rows.push(row);
      row = '';
      if (rows.length > 3) break;
      for (const delimiter of documents) {
        while (i < text.length) {
          const start = i + 1,
            next = text.indexOf('\n', start);
          i = next < 0 ? text.length : next;
          if (text.slice(start, i).replace(/^\t+/, '').trimEnd() === delimiter) break;
        }
      }
      documents.length = 0;
    } else if (/\s/.test(c)) {
      finishWord();
    } else if (c === '>' || c === '<' || text.startsWith('&>', i)) {
      if (/^\d+$/.test(word)) word = '';
      finishWord();
      const doc = /^<<-?(?!<)[ \t]*(?:'([^']+)'|"([^"]+)"|\\?([\w.-]+))/.exec(text.slice(i));
      if (!doc && text.startsWith('<<', i) && !text.startsWith('<<<', i)) break;
      if (doc) {
        documents.push(doc[1] ?? doc[2] ?? doc[3]);
        i += doc[0].length - 1;
      } else {
        i += /^[<>&]+/.exec(text.slice(i))[0].length - 1;
        redirect = true;
      }
    } else if (';|&()'.includes(c)) {
      const op = /^(?:&&|\|\||\|&)/.exec(text.slice(i))?.[0] ?? c;
      finishCommand(op === '(' || op === ')' ? ';' : op);
      i += op.length - 1;
    } else word += c;
  }
  finishCommand(';');
  if (row) rows.push(row);
  return rows;
}

export function toolSummary(event, name, shell, detail) {
  if (shell && detail) return shellSummary(detail);
  if (name === 'view_image' && detail) return [filename(detail)];
  if (name === 'apply_patch' && event.argsJson) {
    let args;
    try {
      args = JSON.parse(event.argsJson);
    } catch {
      /* Some adapters only provide diffs. */
    }
    if (Array.isArray(args?.changes) && args.changes.length) {
      return args.changes
        .filter((c) => typeof c?.path === 'string' && c.path)
        .slice(0, 4)
        .map((c) => (c.kind === 'add' ? 'A' : c.kind === 'delete' ? 'D' : 'M') + '  ' + filename(c.path));
    }
  }
  const diffs = event.presentation?.diffs ?? event.structured?.diffs ?? [];
  return diffs
    .filter((d) => d.path)
    .slice(0, 4)
    .map(
      (d) =>
        (d.oldText === null ? 'A' : d.newText === null || (d.oldStart && d.newText === '') ? 'D' : 'M') +
        '  ' +
        filename(d.path),
    );
}
