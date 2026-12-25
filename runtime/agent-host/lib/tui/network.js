import { button, choice, field, form, section } from './form.js';

export async function hostNetwork(app) {
  let { settings, status } = await app.call('network');
  const summary = () => status.error ? 'Proxy unavailable · ' + status.error : status.proxy ? 'Proxy reachable' : 'Direct';
  await form(app.ui, {
    title: 'Host network · ' + app.host,
    values: { httpProxy: '', httpsProxy: '', socksProxy: '', noProxy: '', ...settings },
    fields: v => [
      section('Saved · ' + status.mode + ' · ' + summary()),
      choice('mode', 'Connection', { auto: 'Auto', manual: 'Manual', direct: 'Direct' }, true),
      ...(v.mode === 'manual' ? [
        field('httpProxy', 'HTTP proxy', 'http://127.0.0.1:7890'),
        field('httpsProxy', 'HTTPS proxy', 'Same as HTTP'),
        field('socksProxy', 'SOCKS · ALL_PROXY', 'Optional · socks5h://host:port'),
        field('noProxy', 'Bypass', 'Comma separated · loopback always bypassed'),
      ] : []),
      button('test', 'Test saved connection'),
    ],
    async action(name) {
      if (name !== 'test') return;
      const result = await app.call('network', { action: 'test' });
      status = result.status;
      const table = [
        '| Service | Result | Latency |',
        '| --- | --- | --- |',
        ...result.checks.map(c => `| ${c.name} | ${c.result} | ${c.ms} ms |`),
      ];
      await app.ui.view('Host network · ' + summary(), table.join('\n'));
    },
    async submit(values) {
      ({ status } = await app.call('network', { action: 'apply', settings: values }));
      app.ui.notice('Host network saved · ' + summary());
    },
  });
}
