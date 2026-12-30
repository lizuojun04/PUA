export function acpDetails() {
  const session = new Map();
  const set = (name, value) => {
    if (value === null) session.delete(name);
    else if (value !== undefined) session.set(name, String(value));
  };
  return {
    auth({ state, accounts = [] }) {
      set('Authentication', state);
      return { lines: [state, ...(accounts ?? []).map(a =>
        [a.active && 'Active', a.label, a.name, a.email, a.organization].filter(Boolean).join(' · '))] };
    },
    update(update) {
      if (update?.sessionUpdate === 'session_info_update') {
        set('Title', update.title);
        set('Updated', update.updatedAt);
      } else if (update?.sessionUpdate === 'usage_update') {
        set('Used', update.used);
        set('Size', update.size);
        if (update.cost !== undefined)
          set('Cost', update.cost ? update.cost.amount + ' ' + update.cost.currency : null);
      }
    },
    read: () => [...session],
  };
}
