import { full, modeId } from './session-modes.js';

export function initialOptions(options = [], access, initialMode) {
  const primary = access && options.find(o => o.category === 'mode' && o.type === 'select');
  let nativeFull;
  const fields = [];
  const entries = [];
  for (const option of options) {
    const id = 'field' + fields.length;
    const label = option.name || option.id;
    const value = option === primary ? initialMode : option.currentValue;
    if (option.type === 'boolean') {
      fields.push({ id, label, type: 'toggle', value });
      entries.push({ id, read: v => ({ configId: option.id, type: 'boolean', value: v }) });
    } else if (option.type === 'select') {
      const choices = new Map();
      for (const group of option.options) {
        for (const item of group.options ?? [group]) {
          if (option === primary && modeId(access, item.value) === full) {
            nativeFull = item.value;
            continue;
          }
          const name = (group.options ? group.name + ' / ' : '') + item.name;
          choices.set(name + ' · ' + item.value, item.value);
        }
      }
      if (option === primary) choices.set('Full Access', full);
      const options = [...choices.keys()];
      const selected = options.find(k => choices.get(k) === value);
      if (selected === undefined) continue;
      fields.push({ id, label, type: 'select', options, value: selected });
      entries.push({ id, read: v => ({ configId: option.id, value: choices.get(v) }) });
    }
  }
  return { fields, changes(values) {
    const changed = entries.filter(({ id }, i) => values[id] !== fields[i].value)
      .map(({ id, read }) => read(values[id]));
    const choice = primary && changed.find(item => item.configId === primary.id);
    const mode = choice?.value ?? initialMode;
    if (choice && mode === full) choice.value = nativeFull;
    return { mode, configOptions: changed.filter(item => item.value !== undefined) };
  } };
}
