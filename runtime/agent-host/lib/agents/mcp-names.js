export const MCP_MANAGER = 'pua_mcp';

const reserved = new Set([MCP_MANAGER, 'phone', 'web_search', 'peers', 'ask_dsh']);

export function userMcpName(name) {
  return typeof name === 'string' && /^[A-Za-z0-9_-]{1,32}$/.test(name) &&
    !name.startsWith('official_') && !reserved.has(name);
}
