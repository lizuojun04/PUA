import { spawn, execFile } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdir, open, readFile, readdir, rename, stat, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const run = promisify(execFile);
const read = async path => JSON.parse(await readFile(path, 'utf8'));
async function save(path, record) {
  const temp = path + '.' + randomUUID();
  await writeFile(temp, JSON.stringify(record), { mode: 0o600 });
  await rename(temp, path);
}

// Linux start ticks distinguish a running worker from a subsequently reused PID.
async function identity(pid) {
  try {
    const proc = await readFile('/proc/' + pid + '/stat', 'utf8');
    const fields = proc.slice(proc.lastIndexOf(')') + 2).split(' ');
    return fields[0] === 'Z' ? null : fields[19];
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return null;
  }
}

const here = fileURLToPath(import.meta.url);
export function jobs(dataRoot) {
  const root = join(dataRoot, 'jobs');
  const file = id => {
    if (typeof id !== 'string' || !/^[a-f0-9]{16}$/.test(id)) throw Error('invalid job id');
    return join(root, id + '.json');
  };
  async function status(id) {
    const job = await read(file(id));
    if (job.state !== 'running') return job;
    if (job.slurm) {
      const { stdout } = await run('squeue', ['-h', '-j', job.slurm, '-o', '%T']).catch(error => {
        // Slurm can already have purged a completed job from the live queue.
        if (/Invalid job id/i.test(error.stderr)) return {stdout:''};
        throw error;
      });
      if (!stdout.trim()) {
        const accounting = await run('sacct', ['-XnP', '-j', job.slurm, '-o', 'State,ExitCode']).catch(() => null);
        const [state, exit] = accounting?.stdout.trim().split('|') ?? [];
        job.state = state?.split(' ')[0].toLowerCase() || 'unknown';
        if (exit) job.exit = exit.trim();
        if (job.state !== 'unknown') await save(file(id), job);
      } else job.schedulerState = stdout.trim();
    } else if (await identity(job.pid) !== job.started) {
      const latest = await read(file(id));
      return latest.state === 'running' ? { ...latest, state: 'interrupted' } : latest;
    }
    return job;
  }

  return {
    async list() {
      await mkdir(root, { recursive: true, mode: 0o700 });
      const names = (await readdir(root)).filter(name => /^[a-f0-9]{16}\.json$/.test(name));
      const rows = await Promise.all(names.map(name => status(name.slice(0,16))));
      return rows.sort((a,b) => b.created - a.created);
    },
    async run({ argv, name, cwd, slurm }) {
      if (!Array.isArray(argv) || !argv.length || argv.some(arg => typeof arg !== 'string' || arg.includes('\0'))) throw Error('command required');
      const folder = cwd === '~' ? homedir() : cwd?.startsWith('~/') ? join(homedir(), cwd.slice(2)) : resolve(cwd || homedir());
      if (!(await stat(folder)).isDirectory()) throw Error('expected a directory');
      await mkdir(root, { recursive: true, mode: 0o700 });
      const id = randomUUID().replaceAll('-', '').slice(0,16);
      const log = join(root, id + '.log');
      const job = { id, name: name || argv[0], cwd: folder, created: Date.now(), state: 'running' };
      if (slurm) {
        const { stdout } = await run('sbatch', ['--parsable', '-o', log, '-e', log, '--', ...argv], { cwd: folder });
        job.slurm = stdout.trim().split(';')[0];
        await save(file(id), job);
        return job;
      }
      const child = spawn(process.execPath, [here, file(id)], { detached: true, cwd: folder, stdio: ['ignore','ignore','ignore','ipc'] });
      return new Promise((accept, reject) => {
        child.once('error', reject);
        child.once('exit', () => reject(Error('job failed to start')));
        child.once('message', result => {
          child.disconnect();
          child.unref();
          if (result.error) reject(Error(result.error));
          else accept(result);
        });
        child.send({ job, argv, log });
      });
    },
    async logs({ id }) {
      file(id);
      const handle = await open(join(root, id + '.log'), 'r');
      try {
        const { size } = await handle.stat();
        const { bytesRead, buffer } = await handle.read(Buffer.alloc(65536), 0, 65536, Math.max(0, size - 65536));
        return { text: buffer.toString('utf8', 0, bytesRead), size };
      } finally { await handle.close(); }
    },
    async stop({ id }) {
      const job = await status(id);
      if (job.state !== 'running') throw Error('job is not running');
      if (job.slurm) await run('scancel', [job.slurm]);
      else process.kill(job.pid, 'SIGTERM');
      return { id };
    },
  };
}

// The worker owns the process group and writes the exit status even across a host upgrade.
if (process.argv[1] === here && process.send) process.once('message', async ({ job, argv, log }) => {
  const path = process.argv[2];
  try {
    job.pid = process.pid;
    job.started = await identity(job.pid);
    const output = await open(log, 'wx', 0o600);
    let cancelled = false;
    const child = spawn(argv[0], argv.slice(1), { detached: true, stdio: ['ignore', output.fd, output.fd] });
    process.on('SIGTERM', () => {
      cancelled = true;
      try { process.kill(-child.pid, 'SIGTERM'); } catch (e) { if (e.code !== 'ESRCH') throw e; }
    });
    const finished = new Promise(accept => {
      child.once('error', error => accept({ error: error.message }));
      child.once('exit', (code, signal) => accept({code,signal}));
    });
    await output.close();
    await save(path, job);
    process.send(job);
    const result = await finished;
    await save(path, { ...job, ...result, ended: Date.now(), state: cancelled ? 'cancelled' : result.code === 0 ? 'completed' : 'failed' });
  } catch (e) {
    await save(path, { ...job, ended: Date.now(), state:'failed', error: e.message });
    if (process.connected) process.send({ error:e.message });
  }
});
