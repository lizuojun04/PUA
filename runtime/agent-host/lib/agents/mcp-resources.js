import { action, input, panel, resourceContent, select, text } from './session-panels.js';
import { MCP_MANAGER } from './mcp-names.js';
import { mcpFailure } from './mcp-access.js';

export function managedResources(loan) {
  const eligible = name => ![MCP_MANAGER, 'peers', 'phone'].includes(name);
  if (!loan.granted && !loan.servers.some(eligible)) return [];
  const title = 'MCP resources';
  const choose = async () => {
    const servers = (loan.granted ? (await loan.granted()).map(s => s.name) : loan.servers).filter(eligible);
    if (!servers.length) return { title, components: [text('Servers', 'No MCP resources granted.')] };
    return { title, components: [select('server', 'Server', servers)],
      actions: [action('resources', 'Resources'), action('templates', 'URI templates'), action('uri', 'Read URI')] };
  };
  const back = action('servers', 'Choose server');
  const prompt = (server, uri = '') => ({ title, state: { server }, components: [
    text('Server', server), input('uri', 'Resource URI', uri),
  ], actions: [action('read', 'Read'), back] });
  async function run({ signal, action: id, values, state }) {
    if (id === 'servers') return choose();
    const server = state?.server ?? values.server;
    if (id === 'uri') return prompt(server);
    const request = (method, params) => loan.request(server, method, params, signal);
    try {
      if (id === 'read' || id === 'open') {
        const uri = id === 'read' ? values.uri : state.entries.get(values.item);
        if (id === 'open' && state.templates) return prompt(server, uri);
        const { contents } = await request('resources/read', { uri });
        return { title, components: contents.length ? contents.map(resourceContent) : [text('URI', uri)], actions: [back] };
      }
      const templates = id === 'next' ? state.templates : id === 'templates';
      const page = await request(templates ? 'resources/templates/list' : 'resources/list', { cursor: state?.cursor });
      const items = templates ? page.resourceTemplates : page.resources;
      const entries = new Map(items.map((item, index) => {
        const uri = templates ? item.uriTemplate : item.uri;
        return [(index + 1) + ' · ' + item.name + ' · ' + uri, uri];
      }));
      return { title, state: { server, templates, cursor: page.nextCursor, entries },
        components: entries.size ? [select('item', server, [...entries.keys()])] : [text(server, 'None advertised')],
        actions: [...(entries.size ? [action('open', templates ? 'Fill in URI' : 'Read')] : []),
          ...(page.nextCursor ? [action('next', 'Next page')] : []), back] };
    } catch (error) {
      return { title, components: [text(server, mcpFailure(error))], actions: [back] };
    }
  }
  return [panel('mcp-resources', title, choose, run)];
}
