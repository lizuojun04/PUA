import { readFileSync } from 'node:fs';

export default function register(pi) {
  const servers = JSON.parse(readFileSync(3, 'utf8'));
  for (const { name, command, args, env } of servers)
    pi.registerMcpServer(name, { command, args, env });
}
