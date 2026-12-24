import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const run = promisify(execFile);

const readings = new WeakMap();

export function invalidateAgyUsage(hub) {
  readings.delete(hub);
}

export async function agyUsage(hub, refresh = false) {
  const backends = await hub.list({ only: ['acp:agy'], mode: 'fast' });
  const agent = backends.find(b => b.id === 'acp:agy');
  if (!agent?.executablePath || agent.activeChannel || agent.apiKey)
    throw Error('Antigravity usage requires official sign-in on this host');
  const current = readings.get(hub);
  if (current?.path === agent.executablePath && (current.pending || (!refresh && current.until > Date.now())))
    return current.result;
  const reading = { path: agent.executablePath, pending: true };
  reading.result = readUsage(agent.executablePath).then(buckets => {
    const now = Date.now();
    reading.until = Math.min(now + 30000, ...buckets.map(b => b.resetsAt).filter(time => time > now));
    for (const b of buckets) {
      if (b.resetsAt > now || !b.resetsAt)
        hub.notifications?.events.quota('Antigravity', 'acp:agy', b.window, b.left, b.resetsAt, b.group);
    }
    return buckets;
  }).finally(() => { reading.pending = false; });
  readings.set(hub, reading);
  return reading.result;
}

async function readUsage(executable) {
  const env = { ...process.env, AGY_ENABLE_SHARED_SERVER: '1' };
  delete env.GEMINI_API_KEY;
  delete env.GOOGLE_GEMINI_BASE_URL;
  let result;
  try {
    const command = run(executable, ['usage', '--json'], { env, timeout: 15000 });
    command.child.stdin.end();
    result = JSON.parse((await command).stdout);
  } catch {
    throw Error('Could not read Antigravity usage. Check agy usage --json on this host.');
  }
  const groups = result.status === 'SUCCESS' && result.command?.data?.groups;
  if (!Array.isArray(groups)) throw Error('Antigravity did not report account usage');
  return groups.flatMap(group => (group.buckets || []).flatMap(bucket => {
    const fraction = bucket.remaining_fraction;
    if (!Number.isFinite(fraction) || fraction < 0 || fraction > 1) return [];
    const resetsAt = Date.parse(bucket.reset_time);
    return [{
      group: group.name, window: bucket.window, left: Math.round(fraction * 100),
      ...(Number.isFinite(resetsAt) && { resetsAt }),
    }];
  }));
}
