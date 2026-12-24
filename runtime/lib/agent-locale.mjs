export function withHostLocale(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  for (const [agent, suffix] of [['Claude', ''], ['Codex', '2']]) {
    const start = source.indexOf('var localeSource' + suffix + ' =');
    const end = source.indexOf('function ' + agent.toLowerCase() + 'Locale()', start);
    if (start < 0 || end < 0) throw Error('Review ' + agent + ' backend locale');
    source = source.slice(0, start) + source.slice(end);
  }
  source = source
    .replace(/^ +(?:if \([^\n]+\) )?install(?:Claude|Codex)Locale\(.*\);\n/gm, '')
    .replace(/localeSource2?\(\)/g, 'backendLocale()')
    .replace(/text: ([^?,:\n]+) \? (codex|claude)Text\((.+?)\) : \2Text\(/g,
      (_, condition, agent, args) => {
        const catalog = agent === 'codex' ? 'texts2' : 'texts';
        return `...${condition} ? noticeText(${catalog}, ${args}) : noticeText(${catalog}, `;
      })
    .replace('key: "codex-login", text: text2', 'key: "codex-login", ...text2')
    .replace(/(\bnotice\([^,\n]+, )codexText\(/g, '$1noticeText(texts2, ')
    .replaceAll('text: codexText(', '...noticeText(texts2, ')
    .replaceAll('text: claudeText(', '...noticeText(texts, ')
    .replaceAll('text: acpText(host.locale(), ', '...noticeText(acpTexts, ');
  if (/localeSource|install(?:Claude|Codex)Locale/.test(source) || !source.includes('...noticeText(texts2, "codex-retrying"')) {
    throw Error('Review backend localization at the upstream boundary');
  }
  return Buffer.from(source + `
import { AsyncLocalStorage } from "node:async_hooks";
const detectionLocale = new AsyncLocalStorage();
function backendLocale() {
  return detectionLocale.getStore() ?? "en";
}
for (const backend of [codexBackend, claudeBackend]) {
  const detect = backend.detect;
  backend.detect = host => detectionLocale.run(host.locale(), () => detect.call(backend, host));
}
function noticeText(catalog, key, params = {}) {
  const render = lang => fillTemplate(pickLocalizedText(catalog[key][lang], lang, params) ?? key, params);
  return { text: render("en"), localizedText: { zh: render("zh") } };
}
`);
}
