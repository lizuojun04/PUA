import { execFile } from 'node:child_process';
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { homedir, userInfo } from 'node:os';
import { dirname, join } from 'node:path';

const NAME = 'pua';

const run = (file, args, input) => new Promise((resolve, reject) => {
  const child = execFile(file, args, { timeout: 15_000 }, (failure, stdout, stderr) => {
    if (failure) reject(Object.assign(new Error(stderr.trim() || failure.message), { code: failure.code }));
    else resolve(stdout);
  });
  if (input !== undefined) child.stdin.end(input);
});
const works = (file, args) => run(file, args).then(() => true, () => false);
const has = async (file, text) => (await readFile(file, 'utf8').catch(() => '')) === text;
async function put(file, text) {
  if (await has(file, text)) return;
  await mkdir(dirname(file), { recursive: true });
  await writeFile(file, text, { mode: 0o600 });
}
const unitArg = text => `"${text.replace(/["\\]/g, '\\$&').replaceAll('%', '%%').replaceAll('$', '$$$$')}"`;
const cronArg = text => `'${text.replaceAll("'", "'\\''").replaceAll('%', '\\%')}'`;

const systemd = node => {
  const file = join(process.env.XDG_CONFIG_HOME || join(homedir(), '.config'), 'systemd', 'user', `${NAME}.service`);
  const text = script => `[Unit]
Description=PUA agents

[Service]
ExecStart=${unitArg(node)} ${unitArg(script)}
KillMode=mixed

[Install]
WantedBy=default.target
`;
  return {
    on: () => works('systemctl', ['--user', 'is-enabled', '--quiet', NAME]),
    current: script => has(file, text(script)),
    async enable(script) {
      await put(file, text(script));
      await run('systemctl', ['--user', 'daemon-reload']);
      await run('systemctl', ['--user', 'enable', NAME]);
      await run('loginctl', ['enable-linger']).catch(() => {});
    },
    async disable() {
      await run('systemctl', ['--user', 'disable', NAME]);
      await rm(file, { force: true });
      await run('systemctl', ['--user', 'daemon-reload']);
    },
    async needsLogin() {
      const linger = await run('loginctl', ['show-user', userInfo().username, '--property=Linger']).catch(() => '');
      return linger.trim() !== 'Linger=yes';
    },
  };
};

const cron = node => {
  const mark = `# ${NAME}`;
  const command = script => `@reboot ${cronArg(node)} ${cronArg(script)} >/dev/null 2>&1 ${mark}`;
  const others = async () => (await run('crontab', ['-l']).catch(() => '')).split('\n').filter(line => line && !line.endsWith(mark));
  const save = lines => run('crontab', ['-'], lines.map(line => `${line}\n`).join(''));
  return {
    on: async () => (await run('crontab', ['-l']).catch(() => '')).split('\n').some(line => line.endsWith(mark)),
    current: async script => (await run('crontab', ['-l']).catch(() => '')).split('\n').includes(command(script)),
    enable: async script => { await save([...await others(), command(script)]); },
    disable: async () => { await save(await others()); },
  };
};

async function mechanism(node) {
  if (await works('systemctl', ['--user', 'show-environment'])) return systemd(node);
  if (await run('crontab', ['-l']).then(() => true, failure => failure.code === 1)) return cron(node);
}

export async function readAutostart() {
  const entry = await mechanism(process.execPath);
  if (!entry) return { supported: false, on: false };
  const on = await entry.on();
  return { supported: true, on, ...(on && await entry.needsLogin?.() ? { needsLogin: true } : {}) };
}

export async function refreshAutostart(script) {
  const entry = await mechanism(process.execPath);
  if (await entry?.on() && !await entry.current(script)) await entry.enable(script);
}

export async function setAutostart(on, script) {
  const entry = await mechanism(process.execPath);
  if (!entry) throw Object.assign(new Error('this computer has neither systemd nor cron for this user'), { code: 'unsupported' });
  if (on) await entry.enable(script);
  else if (await entry.on()) await entry.disable();
  return readAutostart();
}
