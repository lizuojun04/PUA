function form(text, unit, trim, count) {
  return {
    title: 'Measure text',
    components: [
      { type: 'input', id: 'source', label: 'Text', required: true, value: text },
      { type: 'select', id: 'unit', label: 'Unit', options: ['Bytes', 'Code points'], value: unit },
      { type: 'toggle', id: 'trim', label: 'Trim whitespace', value: trim },
      ...(count !== undefined ? [{ type: 'table', columns: ['Unit', 'Count'], rows: [[unit, String(count)]] }] : []),
    ],
    actions: [{ id: 'measure', label: 'Measure' }, { id: 'done', label: 'Done' }],
  };
}

export const panels = {
  measure: {
    open: ({ args }) => form(args, 'Bytes', false),
    action({ action, values: { source, unit, trim } }) {
      if (action === 'done') return { closed: true };
      const text = trim ? source.trim() : source;
      return form(source, unit, trim, unit === 'Bytes' ? Buffer.byteLength(text) : [...text].length);
    },
  },
};
