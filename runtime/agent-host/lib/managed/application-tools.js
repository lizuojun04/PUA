import { directorySources } from '../agents/directory-plugins.js';
import { randomBytes } from 'node:crypto';
import { mkdir, writeFile } from 'node:fs/promises';
import { isAbsolute, join } from 'node:path';
import { mobileConnectors } from './connectors.js';
import { directoryPage, directoryVariant, npmSupport } from './mcp-directory.js';
import { importServers, parseMcpJson } from './import-servers.js';
import { mobileCatalog } from './catalog.js';
import { mcpManager, updatedSettings } from './mcp-manager.js';

export async function applicationTools({ dir, anchor, origin, phone, web = {} }) {
  const connectors = await mobileConnectors({ dir, anchor, origin });
  const access = await mobileCatalog({ dir, phone, web, anchor, connectors });
  access.manager = mcpManager(access, connectors);
  return {
    access,
    callback: connectors.callback,
    async close() {
      await access.shutdown();
      await connectors.close();
    },
    async request(request) {
      switch (request.action) {
        case 'handoff': {
          const folder = join(dir, 'handoffs');
          await mkdir(folder, { recursive: true, mode: 0o700 });
          const path = join(folder, randomBytes(16).toString('hex') + '.md');
          await writeFile(path, request.text, { mode: 0o400, flag: 'wx' });
          return ({ path });
        }
        case 'connectors':
          try { return (await connectors.manage(request)); }
          catch { throw new Error('connector-operation-failed'); }
        case 'mcp-import': {
          const roots = request.cwd && isAbsolute(request.cwd) ? [request.cwd] : [];
          return importServers({ dir, anchor, access, workspaces: roots }, request.pick, request.grant);
        }
        case 'mcp-json': return parseMcpJson(request.data);
        case 'mcp-directory-sources': return { sources: directorySources };
        case 'mcp-directory': return directoryPage(request);
        case 'mcp-variant': return directoryVariant(request.variant);
        case 'mcp-npm-support': return npmSupport(request);
        case 'mcp-update': {
          const { name, revision } = request;
          const { settings } = await access.settings(request);
          const next = await updatedSettings(settings, undefined, AbortSignal.timeout(20000));
          if (JSON.stringify(next.args) === JSON.stringify(settings.args)) return ({ current: true });
          await access.edit({ name, revision, settings: next });
          return ({ current: false });
        }
        case 'mcp-service': return (await access.service(request));
        case 'mcp-settings': return (await access.settings(request));
        case 'mcp': {
          const settings = request.variant ? await directoryVariant(request.variant, request.values ?? {}) : request.settings;
          await access.edit({ ...request, settings });
          return {};
        }
        default: throw new Error('invalid-action');
      }
    },
  };
}
