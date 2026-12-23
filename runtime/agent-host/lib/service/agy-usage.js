import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const run = promisify(execFile);

export async function agyUsage(hub) {
  const backends = await hub.list({ only: ['acp:agy'], mode: 'fast' });
  const agent = backends.find(b => b.id === 'acp:agy');
  if (!agent?.executablePath || agent.activeChannel || agent.apiKey)
    throw Error('Antigravity usage requires official sign-in on this host');
  const env = { ...process.env, AGY_ENABLE_SHARED_SERVER: '1' };
  delete env.GEMINI_API_KEY;
  delete env.GOOGLE_GEMINI_BASE_URL;
  // The CLI envelope includes account data and unrelated token counters.
  let result;
  try {
    const command = run(agent.executablePath, ['usage', '--json'], { env, timeout: 15000 });
    // agy waits for EOF when its input is a pipe.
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
