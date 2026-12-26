// Sandbox URLs identify files on the session host, never a directory grant.
export const sandboxRoot = '/mnt/data';
export function sandboxPath(url) {
  if (!/^sandbox:\/mnt\/data\//i.test(url)) return;
  let path;
  try {
    path = decodeURIComponent(url.slice('sandbox:'.length).split(/[?#]/, 1)[0]);
  } catch { return; }
  if (!path.startsWith(sandboxRoot + '/') || /[\\\x00-\x1f\x7f]/.test(path)) return;
  if (path.slice(1).split('/').some(part => !part || part === '.' || part === '..')) return;
  return path;
}

// Rebuild from the same events on resume. Keep only completed targets and
// the unfinished link at the end of a streaming text fragment.
export class SandboxLinks {
  files = new Set();
  #tails = new Map();

  accept(event) {
    const { type, attemptId } = event;
    if (type === 'assistant.message') {
      this.#tails.delete(attemptId);
      this.#scan(event.text || (event.blocks ?? []).filter(b => b.type === 'text').map(b => b.text).join(''));
    } else if (type === 'assistant.delta' && event.delta?.kind === 'text') {
      const text = (this.#tails.get(attemptId) ?? '') + event.delta.text;
      this.#scan(text);
      const start = Math.max(text.lastIndexOf(']('), text.lastIndexOf('<'));
      const tail = text.slice(start + (text[start] === ']' ? 2 : 1)).trimStart();
      if (start >= 0 && !/[\n)>]/.test(tail) && ('sandbox:'.startsWith(tail.toLowerCase()) || /^sandbox:/i.test(tail))) {
        this.#tails.set(attemptId, text.slice(start));
      } else if (text.endsWith(']')) this.#tails.set(attemptId, ']');
      else this.#tails.delete(attemptId);
    } else if (type === 'turn.end') {
      this.#tails.clear();
    }
  }

  #scan(text) {
    for (const match of text.matchAll(/<(sandbox:[^<>\n]+)>|\]\(\s*(sandbox:(?:[^\s()<>]|\([^()\s]*\))+)(?=[\s)])/gi)) {
      const path = sandboxPath(match[1] ?? match[2]);
      if (path) this.files.add(path);
    }
  }
}
