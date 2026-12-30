export function initialOptions(options = []) {
  const fields = [];
  const entries = [];
  for (const option of options) {
    const id = 'field' + fields.length;
    const label = option.name || option.id;
    const value = option.currentValue;
    if (option.type === 'boolean') {
      fields.push({ id, label, type: 'toggle', value });
      entries.push({ id, read: v => ({ configId: option.id, type: 'boolean', value: v }) });
    } else if (option.type === 'select') {
      const choices = new Map();
      for (const group of option.options) {
        for (const item of group.options ?? [group]) {
          const name = (group.options ? group.name + ' / ' : '') + item.name;
          choices.set(name + ' · ' + item.value, item.value);
        }
      }
      const options = [...choices.keys()];
      const selected = options.find(k => choices.get(k) === value);
      if (selected === undefined) continue;
      fields.push({ id, label, type: 'select', options, value: selected });
      entries.push({ id, read: v => ({ configId: option.id, value: choices.get(v) }) });
    }
  }
  return { fields, changes: values => entries
    .filter(({ id }, i) => values[id] !== fields[i].value)
    .map(({ id, read }) => read(values[id])) };
}
