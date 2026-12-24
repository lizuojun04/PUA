import { cleanAgentDiagnostic } from '../agents/diagnostics.js';
import { execFile, spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const logo = fileURLToPath(new URL('./pua.png', import.meta.url));
const icon = readFileSync(logo).toString('base64').match(/.{1,1536}/g);
const base64 = text => Buffer.from(text).toString('base64');
const clean = value => cleanAgentDiagnostic(String(value || '')).replace(/[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, ' ').replace(/\s+/gu, ' ').trim();
const clip = (text, n) => Array.from(text).length > n ? Array.from(text).slice(0, n - 1).join('') + '…' : text;
const join = parts => parts.map(clean).filter(Boolean).join(' · ');

function elapsed(ms) {
  const s = Math.floor(ms / 1000);
  return [s >= 3600 && Math.floor(s / 3600) + 'h', s >= 60 && Math.floor(s / 60) % 60 + 'm', s % 60 + 's'].filter(Boolean).join(' ');
}

export function formatNotification(host, item, settings) {
  const symbol = item.error ? '✗' : item.attention ? '!' : item.group === 'complete' || item.group === 'maintenance' ? '✓' : '•';
  const title = symbol + ' ' + clean(item.event);
  const duration = settings.duration && Number.isFinite(item.duration) && elapsed(item.duration);
  const body = [
    clean(host),
    join([item.agent, (settings.title || !item.key) && clip(clean(item.title), 74)]),
    join([settings.workspace && clip(clean(item.cwd), 70), duration && (item.key || item.error ? duration : 'Completed in ' + duration)]),
    settings.preview && clip(clean(item.preview), 90),
  ].filter(Boolean).join('\n');
  return { title, body, critical: !!item.attention };
}

// https://sw.kovidgoyal.net/kitty/desktop-notifications/
export function kittyNotification(id, notice, tmux) {
  const osc = (meta, data = '') => {
    const bytes = '\x1b]99;i=' + id + ':' + meta + ';' + data + '\x1b\\';
    return tmux ? '\x1bPtmux;' + bytes.replaceAll('\x1b', '\x1b\x1b') + '\x1b\\' : bytes;
  };
  if (!notice) return osc('p=close');
  return osc('d=0:e=1:f=' + base64('PUA') + ':u=' + (notice.critical ? 2 : 1), base64(notice.title)) +
    icon.map(chunk => osc('d=0:e=1:p=icon', chunk)).join('') +
    osc('p=body:e=1', base64(notice.body));
}

const markup = s => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

export function desktop(notice, open, done) {
  const args = ['-a', 'PUA', '-i', logo, '-p', '-u', notice.critical ? 'critical' : 'normal'];
  if (open) args.push('-A', 'default=Open session');
  args.push('--', notice.title, markup(notice.body));
  return new Promise((resolve, reject) => {
    const child = spawn('stdbuf', ['-oL', 'notify-send', ...args], { stdio: ['ignore', 'pipe', 'ignore'] });
    child.once('error', reject);
    let id, buffer = '';
    child.stdout.setEncoding('utf8').on('data', text => {
      buffer += text;
      const lines = buffer.split('\n');
      buffer = lines.pop();
      for (const line of lines) {
        if (/^\d+$/.test(line)) {
          id = line;
          resolve(() => {
            execFile('gdbus', ['call', '--session', '--dest', 'org.freedesktop.Notifications',
              '--object-path', '/org/freedesktop/Notifications', '--method',
              'org.freedesktop.Notifications.CloseNotification', id], () => {});
            child.kill();
          });
        } else if (line === 'default') open?.();
      }
    });
    child.once('close', () => {
      if (!id) reject(Error('Desktop notification service unavailable'));
      else if (open) done();
    });
  });
}
